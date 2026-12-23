//
//  PairingHost.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Remote Pairing the iOS 27 way: this app advertises a host, the iPhone picks
//  it under Settings › Privacy & Security › Developer Mode and types the PIN.
//  Works for another iPhone on the same Wi-Fi, or for this one.
//

import Network
import SwiftUI
import UIKit
import UserNotifications

struct PairedPeer {
    let host: String
    let name: String
}

/// The extra half minute iOS gives an app that just left the screen.
@MainActor
private final class BackgroundGrace {
    private var task = UIBackgroundTaskIdentifier.invalid

    func begin() {
        task = UIApplication.shared.beginBackgroundTask {
            MainActor.assumeIsolated { self.end() }
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

@MainActor
final class PairingHost: ObservableObject {
    @Published private(set) var pin: String?
    @Published private(set) var isWaiting = false

    private var service: NetService?
    private var port: UInt16 = 0

    func pair(name: String, output: URL) async throws -> PairedPeer {
        guard !isWaiting else { throw BridgeError(message: "Pairing is already waiting.") }
        isWaiting = true
        // Gives time to switch to Settings when pairing this same iPhone.
        let grace = BackgroundGrace()
        grace.begin()
        BackgroundKeepAlive.shared.begin("pairing")
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        defer {
            service?.stop()
            service = nil
            pin = nil
            isWaiting = false
            port = 0
            BackgroundKeepAlive.shared.end("pairing")
            grace.end()
        }

        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let result = try await Bridge.run(["op": "pair_host", "name": name, "out_path": output.path]) { [weak self] event in
            let kind = event["event"] as? String
            let identifier = event["identifier"] as? String ?? ""
            let port = event["port"] as? Int ?? 0
            let records = event["txt"] as? [[String]] ?? []
            let code = event["pin"] as? String
            DispatchQueue.main.async { [weak self] in
                if kind == "advertise" {
                    self?.advertise(identifier: identifier, port: port, records: records)
                } else if kind == "pin", let code {
                    self?.show(pin: code)
                }
            }
            return ""
        }
        guard let info = result as? [String: Any], let host = info["host"] as? String else {
            throw BridgeError(message: "Pairing returned no address.")
        }
        return PairedPeer(host: host, name: info["name"] as? String ?? "iPhone")
    }

    /// Unblocks the waiting listener by connecting to it and hanging up.
    func cancel() {
        guard isWaiting, let target = NWEndpoint.Port(rawValue: port) else { return }
        let connection = NWConnection(host: "127.0.0.1", port: target, using: .tcp)
        connection.stateUpdateHandler = { [weak connection] state in
            if case .ready = state { connection?.cancel() }
        }
        connection.start(queue: .global())
    }

    private func advertise(identifier: String, port: Int, records: [[String]]) {
        self.port = UInt16(clamping: port)
        var txt: [String: Data] = [:]
        for pair in records where pair.count == 2 {
            txt[pair[0]] = Data(pair[1].utf8)
        }
        let service = NetService(domain: "local.", type: "_remotepairing-pairable-host._tcp.", name: identifier, port: Int32(port))
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        self.service = service
    }

    private func show(pin: String) {
        self.pin = pin
        let content = UNMutableNotificationContent()
        content.title = "Pairing code"
        content.body = pin
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ExtraToolsPIN", content: content, trigger: nil))
    }
}

struct PairingHostStatus: View {
    @ObservedObject var host: PairingHost

    var body: some View {
        if host.isWaiting {
            VStack(alignment: .leading, spacing: 8) {
                if let pin = host.pin {
                    HStack(spacing: 12) {
                        Text(pin).font(.largeTitle.weight(.bold).monospacedDigit())
                        Button {
                            UIPasteboard.general.string = pin
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Copy pairing code")
                    }
                    Text("Type this code on the iPhone being paired.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Waiting for the iPhone…", systemImage: "dot.radiowaves.left.and.right")
                        .font(.footnote)
                }
                Button("Cancel", role: .destructive) { host.cancel() }
                    .font(.subheadline)
            }
        }
    }
}

/// Creates a remote pairing file for this iPhone, with no computer.
struct SelfPairingCard: View {
    @ObservedObject var controller: PairingController
    @StateObject private var host = PairingHost()
    @State private var status: String?
    @State private var showsDeveloperModeHelp = false

    var body: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pair this iPhone").font(ExtraToolsTheme.titleFont())
                Text("Needs iOS 27, Wi-Fi and Developer Mode. Tap the button, then open Settings › Privacy & Security › Developer Mode, pick “Extra Tools” and enter the code (also sent as a notification). Come back within half a minute.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PairingHostStatus(host: host)
                ExtraToolsPrimaryButton(
                    title: "Pair this iPhone",
                    systemImage: "iphone.radiowaves.left.and.right",
                    tint: .teal,
                    isEnabled: Bridge.isAvailable && !host.isWaiting
                ) {
                    Task { await pair() }
                }
                ExtraToolsPrimaryButton(
                    title: "Enable Developer Mode",
                    systemImage: "gearshape.2",
                    tint: .orange
                ) {
                    showsDeveloperModeHelp = true
                }
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .alert("Enable Developer Mode", isPresented: $showsDeveloperModeHelp) {
            Button("Open Settings") {
                openDeveloperModeSettings()
            }
            Button("OK", role: .cancel) { }
        } message: {
            Text("Open Settings › Privacy & Security › Developer Mode and turn it on. Restart the iPhone if iOS asks. Then come back and tap Pair this iPhone. iOS may show a confirmation prompt on the iPhone before pairing.")
        }
    }

    private func openDeveloperModeSettings() {
        if let url = URL(string: "App-Prefs:root=Privacy&path=DEVELOPER") {
            UIApplication.shared.open(url)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func pair() async {
        status = nil
        do {
            try FileManager.default.createDirectory(
                at: PairingStore.shared.mirrorDirectory,
                withIntermediateDirectories: true
            )
            // Write the generated pairing directly into Extra Tools' persistent
            // mirror. It is never a temporary file and is never deleted after
            // the install; Reset / Unpair is the only removal path.
            let output = PairingStore.shared.remotePairingMirrorURL
            _ = try await host.pair(name: "Extra Tools", output: output)
            try PairingStore.shared.install(Data(contentsOf: output), kind: .remoteRP)
            controller.refresh()
            status = "Paired. Saved and kept in SideStore and Extra Tools until you tap Reset / Unpair."
        } catch {
            status = error.localizedDescription
        }
    }
}
