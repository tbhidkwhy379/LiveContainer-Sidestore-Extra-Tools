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

    @AppStorage(VPNMode.storageKey) private var vpnMode = VPNMode.wireGuard.rawValue

    @State private var storageStatus = SecureAccountStore.shared.status
    @State private var exported: ExtraToolsExportedProfile?
    @State private var errorMessage: String?
    @State private var lastExport: String? = WireGuardExport.lastExportText

    private let repositoryURL = URL(string: "https://github.com/tbhidkwhy379/LiveContainer-Sidestore-Extra-Tools")!

    private var mode: VPNMode { VPNMode(rawValue: vpnMode) ?? .wireGuard }

    var body: some View {
        NavigationStack {
            Form {
                tunnelSection
                storageSection
                pairingSection
                aboutMeSection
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

    // MARK: - Tunnel

    private var tunnelSection: some View {
        Section {
            Picker("Tunnel", selection: $vpnMode) {
                ForEach(VPNMode.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }

            ForEach(Array(mode.setupSteps.enumerated()), id: \.offset) { index, step in
                Label {
                    Text(step)
                        .font(.footnote)
                } icon: {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(.secondary)
            }

            if mode == .wireGuard {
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
            } else {
                LabeledContent("LocalDevVPN", value: "Used from your installed app")
                LabeledContent("Bundled in this .ipa", value: "No")
            }
        } header: {
            Text("Loopback tunnel")
        } footer: {
            Text(mode == .wireGuard
                 ? "Turn on EMProxy (WireGuard) Server in SideStore, import the profile in the WireGuard app, and keep the tunnel on."
                 : "Extra Tools does not bundle LocalDevVPN. Open the app you already installed and keep its tunnel on. Side by Side and Pairing change their steps to match.")
        }
    }

    // MARK: - Storage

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

    // MARK: - Pairing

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

    // MARK: - About

    private var aboutMeSection: some View {
        Section {
            Link(destination: repositoryURL) {
                Label("tbhidkwhy379/LiveContainer-Sidestore-Extra-Tools", systemImage: "link")
                    .font(.footnote)
            }

            LabeledContent("License", value: "AGPL-3.0")
            LabeledContent("Built-in SideStore", value: "Yes, built from source")
            LabeledContent("Upstream notices", value: "Licenses/")
        } header: {
            Text("About me")
        } footer: {
            Text("This repository, the host and Extra Tools are licensed AGPL-3.0. The original LiveContainer and SideStore notices are kept unchanged in /Licenses/. SideStore is built from the pinned source (stable releases only) and embedded in this .ipa; Extra Tools is original code in the same repository.")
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
            Text("About this build")
        } footer: {
            Text("Independent build. Not an official LiveContainer or SideStore release, and not supported by those projects.")
        }
    }
}
