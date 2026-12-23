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

import SwiftUI
import UIKit

@MainActor
final class SideBySideModel: ObservableObject {
    static let shared = SideBySideModel()

    static let releaseURL = URL(string: "https://github.com/tbhidkwhy379/LiveContainer-Sidestore-Extra-Tools/releases/latest/download/UnifiedSideloadHost.ipa")!

    let host = PairingHost()
    @Published private(set) var peer: PairedPeer?
    @Published private(set) var ipa: URL?
    @Published var increasedMemory = true
    @Published private(set) var stage: String?
    @Published private(set) var progress = 0.0
    @Published var message: String?

    private var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ExtraTools/theirs", isDirectory: true)
    }
    private var pairingFile: URL { folder.appendingPathComponent("pairing.plist") }

    var isWorking: Bool { stage != nil }

    func pair() async {
        message = nil
        do {
            peer = try await host.pair(name: "Extra Tools (Side by Side)", output: pairingFile)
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
        message = nil
        stage = "Starting"
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            stage = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
        do {
            let result = try await Bridge.run([
                "op": "install",
                "slot": AppleSession.theirs.slot,
                "host": peer.host,
                "pairing_path": pairingFile.path,
                "ipa_path": ipa.path,
                "increased_memory": increasedMemory,
                "anisette_url": AppleSession.anisetteURL,
            ]) { [weak self] event in
                guard event["event"] as? String == "progress" else {
                    return BridgePrompter.shared.handle(event)
                }
                let stage = event["stage"] as? String ?? ""
                let value = event["value"] as? Double ?? 0
                DispatchQueue.main.async { [weak self] in
                    // A late update must not restart a finished job.
                    guard let self, self.stage != nil else { return }
                    self.stage = stage
                    self.progress = min(max(value, 0), 1)
                }
                return ""
            }
            let handoff = (result as? [String: Any])?["pairing_handoff"] as? String ?? "unknown"
            message = """
            Installed. Pairing handoff: \(handoff). On their iPhone, trust the developer profile under \
            Settings › General › VPN & Device Management, then open the app.
            """
        } catch {
            message = error.localizedDescription
        }
    }

    /// Removes everything about the other person from this iPhone.
    func reset() async {
        await AppleSession.theirs.signOut()
        try? FileManager.default.removeItem(at: folder)
        peer = nil
        ipa = nil
        message = nil
    }

    private func replaceIPA(_ place: (URL) throws -> Void) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("app.ipa")
        try? FileManager.default.removeItem(at: destination)
        ipa = nil
        try place(destination)
        ipa = destination
        message = nil
    }
}
