//
//  DeviceAppsCard.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Every sideloaded app on this iPhone, and Increased Memory Limit for their
//  App IDs. Works with a free Apple ID.
//

import SwiftUI

private struct DeviceApp: Identifiable {
    let id: String
    let name: String
    let hasMemory: Bool
}

struct DeviceAppsCard: View {
    @ObservedObject private var session = AppleSession.mine
    @State private var apps: [DeviceApp] = []
    @State private var chosen: Set<String> = []
    @State private var isBusy = false
    @State private var status: String?

    var body: some View {
        VStack(spacing: 18) {
            AppleSignInCard(session: session, title: "Your Apple ID")

            ExtraToolsCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Apps on this iPhone").font(ExtraToolsTheme.titleFont())
                    Text("Apps installed directly on this iPhone, including LiveContainer itself (com.kdt.livecontainer) so its memory limit and entitlements can be configured. Apps that run inside LiveContainer are not listed. Listing needs the pairing file (Pairing) and the loopback tunnel.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(apps) { app in
                        Toggle(isOn: Binding(
                            get: { chosen.contains(app.id) },
                            set: { if $0 { chosen.insert(app.id) } else { chosen.remove(app.id) } }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.subheadline.weight(.semibold))
                                Text(app.hasMemory ? "Increased memory: on" : "Increased memory: off")
                                    .font(.caption)
                                    .foregroundStyle(app.hasMemory ? ExtraToolsTheme.success : .secondary)
                            }
                        }
                        .disabled(app.hasMemory)
                    }

                    ExtraToolsPrimaryButton(title: "Load installed apps", systemImage: "arrow.clockwise", tint: .purple, isEnabled: Bridge.isAvailable && !isBusy) {
                        Task { await load() }
                    }
                    ExtraToolsPrimaryButton(title: "Turn on Increased Memory Limit", systemImage: "memorychip", tint: .green, isEnabled: session.hasActiveSession && !chosen.isEmpty && !isBusy) {
                        Task { await enable() }
                    }
                    if session.isFreeTeam {
                        Text("Free Apple ID: Increased Memory Limit and App Groups work. Game Center, HealthKit, HomeKit, Multipath and Wi-Fi Info are paid-team only and are stripped clearly.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let status {
                        Text(status)
                            .font(.footnote)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func load() async {
        guard let pairing = PairingStore.shared.activeRemotePairingURL else {
            status = "No remote pairing file yet. Open Pairing first."
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await Bridge.run(["op": "apps", "host": Bridge.thisDevice, "pairing_path": pairing.path])
            let loaded = (result as? [[String: Any]] ?? []).compactMap { entry -> StandaloneApp? in
                guard let id = entry["bundle_id"] as? String,
                      StandaloneAppsCatalog.isStandalone(bundleID: id)
                else { return nil }
                return StandaloneApp(
                    bundleID: id,
                    name: entry["name"] as? String ?? id,
                    hasIncreasedMemory: entry["increased_memory"] as? Bool ?? false
                )
            }
            apps = StandaloneAppsCatalog.mergingHost(loaded).map { app in
                DeviceApp(id: app.bundleID, name: app.name, hasMemory: app.hasIncreasedMemory)
            }
            chosen.formIntersection(apps.map(\.id))
            status = apps.isEmpty ? "No sideloaded apps found." : nil
        } catch {
            status = error.localizedDescription
        }
    }

    private func enable() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await Bridge.run(["op": "enable_memory", "slot": session.slot, "bundle_ids": Array(chosen)])
            let lines = (result as? [[String: Any]] ?? []).map { entry -> String in
                return "\(entry["bundle_id"] as? String ?? ""): \(entry["outcome"] as? String ?? "")"
            }
            status = (lines + ["Now refresh those apps in SideStore. The limit applies once they are signed again."])
                .joined(separator: "\n")
        } catch {
            status = error.localizedDescription
        }
    }
}
