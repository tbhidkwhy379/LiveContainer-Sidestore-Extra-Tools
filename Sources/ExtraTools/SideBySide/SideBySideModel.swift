//
//  SideBySideModel.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  State for setting up another iPhone. A shared object, so switching tabs or
//  opening another page does not cancel pairing or an install.
//
//  The peer pairing, the selected IPA and the refresh preference are saved in
//  Application Support so a later refresh can reuse them without pairing again.
//  Reset / Unpair in Pairing removes the saved pairing; Side by Side keeps the
//  peer pairing and IPA for later refreshes.
//

import Darwin
import Network
import SwiftUI
import UIKit

@MainActor
final class SideBySideModel: ObservableObject {
    static let shared = SideBySideModel()

    static let releaseURL = URL(string: "https://github.com/tbhidkwhy379/LiveContainer-Sidestore-Extra-Tools/releases/latest/download/UnifiedSideloadHost.ipa")!

    private struct PersistedState: Codable {
        var peerHost: String?
        var peerName: String?
        var installedBundleID: String?
        var usesMyAccount: Bool?
        var increasedMemory: Bool?
        var refreshWithMine: Bool?
    }

    let host = PairingHost()
    @Published private(set) var peer: PairedPeer?
    @Published private(set) var ipa: URL?
    @Published private(set) var installedBundleID: String?
    @Published var usesMyAccount = true { didSet { persist() } }
    @Published var increasedMemory = true { didSet { persist() } }
    @Published var refreshWithMine = false { didSet { persist() } }
    @Published private(set) var stage: String?
    @Published private(set) var progress = 0.0
    @Published var message: String?

    private var isLoading = false

    private init() {
        load()
    }

    private var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExtraTools/SideBySide", isDirectory: true)
    }
    private var pairingFile: URL { folder.appendingPathComponent("pairing.plist") }
    private var metadataFile: URL { folder.appendingPathComponent("state.json") }
    private var ipaFile: URL { folder.appendingPathComponent("app.ipa") }

    var isWorking: Bool { stage != nil }

    /// The Apple account used to sign the app for the other iPhone.
    var activeSession: AppleSession {
        usesMyAccount ? AppleSession.mine : AppleSession.theirs
    }

    func pair() async {
        message = nil
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let paired = try await host.pair(name: "Extra Tools (Side by Side)", output: pairingFile)
            peer = paired
            persist()
        } catch {
            message = error.localizedDescription
        }
    }

    /// For iOS 17.4 to 26: a remote pairing file made for their iPhone on a
    /// computer, plus its Wi-Fi address.
    func usePairingFile(_ url: URL, address: String) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard PairingFileParser.inspect(data)?.kind == .remoteRP else {
                throw BridgeError(message: "Pick a remote pairing (RPPairing) file.")
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: pairingFile, options: .atomic)
            peer = PairedPeer(host: address.trimmingCharacters(in: .whitespaces), name: "iPhone")
            message = nil
            persist()
        } catch {
            message = error.localizedDescription
        }
    }

    func useIPA(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try replaceIPA { try FileManager.default.copyItem(at: url, to: $0) }
        } catch {
            message = error.localizedDescription
        }
    }

    func downloadLatest() async {
        stage = "Downloading"
        progress = 0
        defer { stage = nil }
        do {
            let (file, response) = try await URLSession.shared.download(from: Self.releaseURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw BridgeError(message: "No published release yet. Pick an .ipa from Files instead.")
            }
            try replaceIPA { try FileManager.default.moveItem(at: file, to: $0) }
        } catch {
            message = error.localizedDescription
        }
    }

    func install() async {
        guard let peer, let ipa else { return }
        guard activeSession.hasActiveSession else {
            message = usesMyAccount
                ? "Sign in with your Apple ID first. The saved token is restored at launch."
                : "Ask them to sign in with their Apple ID first."
            return
        }
        message = nil
        stage = "Starting"
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundKeepAlive.shared.begin("sideBySide")
        defer {
            stage = nil
            UIApplication.shared.isIdleTimerDisabled = false
            BackgroundKeepAlive.shared.end("sideBySide")
        }
        do {
            let result = try await Bridge.run([
                "op": "install",
                "slot": activeSession.slot,
                "host": peer.host,
                "pairing_path": pairingFile.path,
                "ipa_path": ipa.path,
                "increased_memory": increasedMemory,
                "anisette_url": AppleSession.anisetteURL,
            ]) { [weak self] event in
                SideBySideModel.handleBridgeEvent(event, model: self)
            }
            let info = result as? [String: Any]
            let handoff = info?["pairing_handoff"] as? String ?? "unknown"
            if let bundleID = info?["bundle_id"] as? String {
                installedBundleID = bundleID
                persist()
            }
            var lines = [
                "Installed. Pairing handoff: \(handoff). On their iPhone, trust the developer profile under Settings › General › VPN & Device Management, then open the app."
            ]
            if let unsupported = (info?["entitlement_report"] as? [String: Any])?["unsupported"] as? [[String: Any]],
               !unsupported.isEmpty {
                let keys = unsupported.compactMap { $0["key"] as? String }.joined(separator: ", ")
                lines.append("Apple rejected: \(keys).")
            }
            if refreshWithMine {
                lines.append("Refresh this app when I refresh mine (same Wi-Fi) is on. Use “Refresh my apps + Side by Side app” to refresh both phones.")
            }
            message = lines.joined(separator: "\n")
        } catch {
            message = error.localizedDescription
        }
    }

    /// Triggered by the user on this phone. Starts SideStore's own refresh of
    /// this iPhone's apps, finds the saved paired peer on the same Wi-Fi, and
    /// refreshes their installed Side by Side app as well.
    func refreshBoth() async {
        guard let peer else {
            message = "Pair the other iPhone first."
            return
        }
        message = nil
        // Check that both phones can be refreshed before starting SideStore's
        // own refresh on this iPhone.
        guard refreshWithMine else {
            message = "Turn on “Refresh this app when I refresh mine (same Wi-Fi)” first."
            return
        }
        guard let ipa, installedBundleID != nil else {
            message = "Install the app once on their iPhone first so Extra Tools knows which app to refresh. The .ipa and their pairing are saved for later refreshes."
            return
        }
        guard activeSession.hasActiveSession else {
            message = usesMyAccount
                ? "Sign in with your saved Apple ID so their app can be refreshed without asking them to sign in again."
                : "Sign in with their Apple ID again. Their temporary session is not saved between launches."
            return
        }
        guard FileManager.default.fileExists(atPath: pairingFile.path) else {
            message = "Their saved pairing file is missing. Pair their iPhone again."
            return
        }

        let mineError = triggerMineRefresh()
        stage = "Looking for \(peer.name) on Wi-Fi"
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundKeepAlive.shared.begin("sideBySide")
        defer {
            stage = nil
            UIApplication.shared.isIdleTimerDisabled = false
            BackgroundKeepAlive.shared.end("sideBySide")
        }

        let reachable = await Self.probe(host: peer.host, port: 49152)
        guard reachable else {
            let prefix = mineError.map { "Could not start SideStore's refresh on this iPhone: \($0)\n" } ?? "Your apps are refreshing. "
            message = prefix + "Could not reach \(peer.name) (\(peer.host)) on the same Wi-Fi, so the Side by Side app was not refreshed. Make sure both iPhones are on the same Wi-Fi, the other iPhone is unlocked, and its VPN is off, then try again."
            return
        }

        do {
            let result = try await Bridge.run([
                "op": "install",
                "slot": activeSession.slot,
                "host": peer.host,
                "pairing_path": pairingFile.path,
                "ipa_path": ipa.path,
                "increased_memory": increasedMemory,
                "anisette_url": AppleSession.anisetteURL,
            ]) { [weak self] event in
                SideBySideModel.handleBridgeEvent(event, model: self)
            }
            let info = result as? [String: Any]
            if let bundleID = info?["bundle_id"] as? String {
                installedBundleID = bundleID
                persist()
            }
            let prefix = mineError.map { "Could not start SideStore's refresh on this iPhone: \($0)\n" } ?? "Started refreshing your apps. "
            message = prefix + "Refreshed the app on \(peer.name) over the same Wi-Fi."
        } catch {
            let prefix = mineError.map { "Could not start SideStore's refresh on this iPhone: \($0)\n" } ?? "Started refreshing your apps. "
            message = prefix + "Could not refresh the app on \(peer.name): \(error.localizedDescription)"
        }
    }

    /// Removes everything about the other person from this iPhone. This is the
    /// explicit Done action; it never touches this iPhone's own pairing.
    func reset() async {
        await AppleSession.theirs.signOut(forget: true)
        try? FileManager.default.removeItem(at: folder)
        peer = nil
        ipa = nil
        installedBundleID = nil
        message = nil
    }

    private func replaceIPA(_ place: (URL) throws -> Void) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: ipaFile)
        ipa = nil
        try place(ipaFile)
        ipa = ipaFile
        message = nil
        persist()
    }

    /// Called on the bridge thread. Only hops to the main queue for UI state.
    nonisolated private static func handleBridgeEvent(_ event: [String: Any], model: SideBySideModel?) -> String {
        guard event["event"] as? String == "progress" else {
            return BridgePrompter.shared.handle(event)
        }
        let nextStage = event["stage"] as? String ?? ""
        let value = event["value"] as? Double ?? 0
        DispatchQueue.main.async { [weak model] in
            // A late update must not restart a finished job.
            guard let model, model.stage != nil else { return }
            model.stage = nextStage
            model.progress = min(max(value, 0), 1)
        }
        return ""
    }

    /// Calls the SideStoreSupport helper through dlsym. It starts SideStore's
    /// own Refresh All Apps flow and posts ExtraToolsSideStoreRefreshDidFinish
    /// when it completes. Returns an error text if the helper is missing.
    private func triggerMineRefresh() -> String? {
        let path = Bundle.main.bundlePath + "/Frameworks/SideStoreSupport.framework/SideStoreSupport"
        guard let handle = dlopen(path, RTLD_NOW) else {
            return "SideStoreSupport.framework is not available in this build."
        }
        guard let symbol = dlsym(handle, "extra_tools_refresh_all_apps") else {
            return "The SideStore refresh helper is missing from this build."
        }
        typealias RefreshFunction = @convention(c) () -> Void
        let refresh = unsafeBitCast(symbol, to: RefreshFunction.self)
        refresh()
        return nil
    }

    private static func probe(host: String, port: UInt16, timeout: TimeInterval = 3) async -> Bool {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, let endpointPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
            let lock = NSLock()
            var finished = false
            let finish: (Bool) -> Void = { result in
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled, .waiting:
                    finish(false)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataFile),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data)
        else {
            return
        }
        isLoading = true
        defer { isLoading = false }
        if let host = state.peerHost, !host.isEmpty,
           FileManager.default.fileExists(atPath: pairingFile.path) {
            peer = PairedPeer(host: host, name: state.peerName ?? "iPhone")
        }
        if FileManager.default.fileExists(atPath: ipaFile.path) {
            ipa = ipaFile
        }
        installedBundleID = state.installedBundleID
        usesMyAccount = state.usesMyAccount ?? true
        increasedMemory = state.increasedMemory ?? true
        refreshWithMine = state.refreshWithMine ?? false
    }

    private func persist() {
        guard !isLoading else { return }
        let state = PersistedState(
            peerHost: peer?.host,
            peerName: peer?.name,
            installedBundleID: installedBundleID,
            usesMyAccount: usesMyAccount,
            increasedMemory: increasedMemory,
            refreshWithMine: refreshWithMine
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: metadataFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
