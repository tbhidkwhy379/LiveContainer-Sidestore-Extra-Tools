//
//  ExtraToolsSettingsView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI

struct ExtraToolsSettingsView: View {
    @ObservedObject var pairing: PairingController
    @Environment(\.dismiss) private var dismiss

    @State private var storageStatus = SecureAccountStore.shared.status
    @State private var exported: ExtraToolsExportedProfile?
    @State private var errorMessage: String?
    @State private var lastExport: String? = WireGuardExport.lastExportText

    var body: some View {
        NavigationStack {
            Form {
                storageSection
                tunnelSection
                pairingSection
                aboutSection
            }
            .navigationTitle("Extra Tools Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                pairing.refresh()
                storageStatus = SecureAccountStore.shared.probe()
            }
            .sheet(item: $exported) { item in
                ExtraToolsShareSheet(items: [item.url])
            }
            .alert(
                "Extra Tools",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var storageSection: some View {
        Section {
            LabeledContent("Keychain mode", value: storageStatus.mode.title)

            if let reason = storageStatus.reason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Apple Account material is written to iCloud Keychain. It is never stored in a file or in UserDefaults.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Check again") {
                storageStatus = SecureAccountStore.shared.probe()
            }
        } header: {
            Text("Sign-in storage")
        } footer: {
            Text("A free sideloaded Apple Account often loses the iCloud Keychain entitlement. Extra Tools then keeps credentials in the local encrypted keychain instead, and says so here.")
        }
    }

    private var tunnelSection: some View {
        Section {
            Button {
                do {
                    exported = ExtraToolsExportedProfile(url: try WireGuardExport.exportLoopbackConf())
                    lastExport = WireGuardExport.lastExportText
                } catch {
                    errorMessage = error.localizedDescription
                }
            } label: {
                Label("Export Loopback.conf to WireGuard", systemImage: "square.and.arrow.up")
            }

            LabeledContent("Profile", value: WireGuardExport.isBundled ? "Bundled" : "Missing")
            LabeledContent("Last export", value: lastExport ?? "Never")
        } header: {
            Text("WireGuard")
        } footer: {
            Text("Turn on EMProxy (WireGuard) Server in SideStore, import the profile in the WireGuard app, and keep the tunnel on.")
        }
    }

    private var pairingSection: some View {
        Section {
            LabeledContent("SideStore sees", value: pairing.files.isEmpty ? "No pairing file" : "\(pairing.files.count)")
            Text(pairing.sideStorePath)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            Button("Refresh") { pairing.refresh() }
        } header: {
            Text("Pairing")
        } footer: {
            Text("The built-in SideStore and Extra Tools read the same pairing file. Set it up once, in Extra Tools › Pairing.")
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Module", value: "Extra Tools")
            LabeledContent("Host", value: "LiveContainer + SideStore")
            LabeledContent("License", value: "AGPL-3.0")
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                LabeledContent("Version", value: version)
            }
        } header: {
            Text("About")
        } footer: {
            Text("Independent build. Not an official LiveContainer or SideStore release, and not supported by those projects.")
        }
    }
}
