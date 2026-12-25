//
//  PairingAppsCard.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Writes the active saved pairing file into each detected app that reads one.
//  SideStore and this LiveContainer host are written locally; other apps
//  (StikDebug, AltStore, Feather, ...) are reached through the loopback tunnel.
//

import SwiftUI

final class PairingAppsModel: ObservableObject {
    @Published var targets: [PairingAppTarget] = []
    @Published var status: String?
    @Published private(set) var isBusy = false

    private let store = PairingStore.shared

    private var localTargets: [PairingAppTarget] {
        [
            PairingAppTarget(
                id: "local:SideStore",
                name: "SideStore",
                detail: "Built-in",
                target: "SideStore",
                bundleID: nil,
                isLocal: true
            ),
            PairingAppTarget(
                id: "local:LiveContainer",
                name: "LiveContainer",
                detail: "This app",
                target: "LiveContainer",
                bundleID: nil,
                isLocal: true
            ),
        ]
    }

    func scan() async {
        guard !isBusy else { return }
        isBusy = true
        BackgroundKeepAlive.shared.begin("pairingWrite")
        defer {
            isBusy = false
            BackgroundKeepAlive.shared.end("pairingWrite")
        }

        var found = localTargets
        guard let remote = store.activeRemotePairingURL else {
            targets = found
            status = "Scanning other apps needs a remote pairing file."
            return
        }
        guard Bridge.isAvailable else {
            targets = found
            status = "This build does not contain ExtraToolsBridge.dylib."
            return
        }

        do {
            let result = try await Bridge.run([
                "op": "pairing_apps",
                "host": Bridge.thisDevice,
                "pairing_path": remote.path,
            ])
            let hostBundle = Bundle.main.bundleIdentifier ?? "com.kdt.livecontainer"
            for entry in (result as? [[String: Any]] ?? []) {
                guard let bundleID = entry["bundle_id"] as? String, bundleID != hostBundle else { continue }
                let targetName = entry["name"] as? String ?? bundleID
                let display = entry["display_name"] as? String ?? ""
                found.append(
                    PairingAppTarget(
                        id: "remote:\(bundleID)",
                        name: display.isEmpty ? targetName : display,
                        detail: bundleID,
                        target: targetName,
                        bundleID: bundleID,
                        isLocal: false
                    )
                )
            }
            targets = found
            status = nil
        } catch {
            targets = found
            status = error.localizedDescription
        }
    }

    func write(_ selected: [PairingAppTarget]) async {
        guard !isBusy, !selected.isEmpty else { return }
        guard store.activePairingURL != nil else { return }

        isBusy = true
        BackgroundKeepAlive.shared.begin("pairingWrite")
        defer {
            isBusy = false
            BackgroundKeepAlive.shared.end("pairingWrite")
        }

        var written: [String] = []
        var failed: [String] = []
        for target in selected {
            do {
                if target.isLocal {
                    _ = try store.pushMirrorToSideStore()
                    written.append(target.name)
                } else {
                    guard let remote = store.activeRemotePairingURL else {
                        throw BridgeError(
                            message: "Writing to installed apps needs a remote pairing file (PairingFile_RemoteRP.plist)."
                        )
                    }
                    guard let bundleID = target.bundleID else {
                        throw BridgeError(message: "This app's bundle identifier is missing.")
                    }
                    var request: [String: Any] = [
                        "op": "pairing_write",
                        "host": Bridge.thisDevice,
                        "pairing_path": remote.path,
                        "remote_path": remote.path,
                        "bundle_id": bundleID,
                        "target": target.target,
                        "ios_version": IOSVersion.marketingVersion,
                    ]
                    if let lockdown = store.lockdownPairingURL {
                        request["lockdown_path"] = lockdown.path
                    }
                    _ = try await Bridge.run(request)
                    written.append(target.name)
                }
            } catch {
                failed.append("\(target.name): \(error.localizedDescription)")
            }
        }

        var lines: [String] = []
        if !written.isEmpty {
            lines.append("Wrote the pairing file to \(written.joined(separator: ", ")).")
        }
        if !failed.isEmpty {
            lines.append("Could not write: \(failed.joined(separator: "; "))")
        }
        status = lines.joined(separator: "\n")
    }
}

struct PairingAppsCard: View {
    @ObservedObject var controller: PairingController
    @StateObject private var model = PairingAppsModel()

    private var hasPairingFile: Bool {
        !controller.files.isEmpty
    }

    var body: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.blue)
                    Text("Apps")
                        .font(ExtraToolsTheme.titleFont())
                }

                Text("Apps like SideStore and StikDebug need the pairing file.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !hasPairingFile {
                    Text("Save a pairing file first. Import one or finish pairing above.")
                        .font(.caption)
                        .foregroundStyle(ExtraToolsTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(model.targets) { target in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.name)
                                .font(.subheadline.weight(.semibold))
                            if !target.detail.isEmpty {
                                Text(target.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Write") {
                            Task { await model.write([target]) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!hasPairingFile || model.isBusy)
                    }
                    if target.id != model.targets.last?.id {
                        Divider()
                    }
                }

                ExtraToolsPrimaryButton(
                    title: "Write to all",
                    systemImage: "square.and.arrow.up.on.square",
                    tint: .blue,
                    isEnabled: hasPairingFile && !model.isBusy && !model.targets.isEmpty
                ) {
                    Task { await model.write(model.targets) }
                }

                Button {
                    Task { await model.scan() }
                } label: {
                    Label("Scan again", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)

                if let status = model.status {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task { await model.scan() }
        .onChange(of: controller.files.count) { _, _ in
            Task { await model.scan() }
        }
    }
}
