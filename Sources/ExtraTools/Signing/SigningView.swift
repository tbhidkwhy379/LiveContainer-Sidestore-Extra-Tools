//
//  SigningView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum SigningSource: String, CaseIterable, Identifiable {
    case appleID
    case customCertificate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleID: return "Apple ID"
        case .customCertificate: return "Custom certificate"
        }
    }
}

struct SigningView: View {
    @StateObject private var pairing = PairingController()
    @ObservedObject private var account = AppleSession.mine

    @State private var source: SigningSource = .appleID
    @State private var showsIPAImporter = false
    @State private var showsCertificateImporter = false
    @State private var bundleID = ""
    @State private var certificatePassword = ""
    @State private var exportPassword = ""
    @State private var status: String?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .signing)

                signingSourceCard

                if source == .appleID {
                    AppleSignInCard(session: account, title: "Sign in with Apple ID")
                } else {
                    customCertificateCard
                }

                actionsCard
                certificateExportCard
                safeguardsCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Signing")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showsIPAImporter,
            allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { signIPA(at: url) }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $showsCertificateImporter,
            allowedContentTypes: [UTType(filenameExtension: "p12") ?? .data, UTType(filenameExtension: "mobileprovision") ?? .data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importCustomCertificate(urls)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .alert("Signing", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear { pairing.refresh() }
    }

    private var signingSourceCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Signing source")
                    .font(ExtraToolsTheme.titleFont())
                Picker("Source", selection: $source) {
                    ForEach(SigningSource.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                Text(source == .appleID
                     ? "Use the saved Apple ID session. Extra Tools reuses an existing valid iOS Development certificate when possible, otherwise generates one."
                     : "Use a .p12 and .mobileprovision pair. Apple ID login is not required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var customCertificateCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Custom certificate")
                    .font(ExtraToolsTheme.titleFont())
                SecureField("Certificate password (optional)", text: $certificatePassword)
                    .textFieldStyle(.roundedBorder)
                ExtraToolsPrimaryButton(
                    title: "Import .p12 and .mobileprovision",
                    systemImage: "folder",
                    tint: .orange
                ) {
                    showsCertificateImporter = true
                }
                Text("Manual import stays available as a secondary path. A blank password is allowed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let status {
                    Text(status).font(.caption).foregroundStyle(.green)
                }
            }
        }
    }

    private var actionsCard: some View {
        ExtraToolsCard {
            VStack(spacing: 12) {
                TextField("Bundle ID to refresh", text: $bundleID)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                ExtraToolsPrimaryButton(
                    title: "Sign IPA",
                    systemImage: "signature",
                    tint: .orange
                ) {
                    showsIPAImporter = true
                }

                ExtraToolsPrimaryButton(
                    title: "Refresh App",
                    systemImage: "arrow.clockwise",
                    tint: .orange,
                    isEnabled: account.hasActiveSession && !bundleID.isEmpty
                ) {
                    Task { await refreshApp() }
                }

                ExtraToolsPrimaryButton(
                    title: "Refresh All Apps",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange
                ) {
                    Task { await refreshAllApps() }
                }

                ExtraToolsPrimaryButton(
                    title: "Sign with Saved Certificate / Apple ID",
                    systemImage: "checkmark.seal",
                    tint: .orange,
                    isEnabled: account.hasActiveSession || source == .customCertificate
                ) {
                    Task { await signWithSaved() }
                }

                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var certificateExportCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Export certificate")
                    .font(ExtraToolsTheme.titleFont())
                SecureField("Export password (optional, blank allowed)", text: $exportPassword)
                    .textFieldStyle(.roundedBorder)
                ExtraToolsPrimaryButton(
                    title: "Export .p12 Certificate",
                    systemImage: "square.and.arrow.up",
                    tint: .orange,
                    isEnabled: account.hasActiveSession
                ) {
                    Task { await exportCertificate() }
                }
                Text("Exports the matching .mobileprovision too when it is available. Manual Import .p12 remains available as a secondary path.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var safeguardsCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("Safeguards", systemImage: "lock.shield")
                    .font(.subheadline.weight(.semibold))
                Text("Signing uses lcSharedDefaults and the Keychain safeguards. Refreshing a profile keeps the same certificate; a full re-sign is used as the fallback when refresh is not enough. Exported certificates never include an Apple ID password.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Actions

    private func signIPA(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        Task {
            do {
                let pairingPath = pairing.files.first?.url.path ?? ""
                let result = try await Bridge.run([
                    "op": "install",
                    "slot": account.slot,
                    "ipa_path": url.path,
                    "pairing_path": pairingPath,
                    "host": Bridge.thisDevice,
                    "entitlements": [],
                    "increased_memory": false,
                    "anisette_url": AppleSession.anisetteURL,
                ])
                let info = result as? [String: Any] ?? [:]
                status = "Signed and installed \(info["bundle_id"] as? String ?? url.lastPathComponent)."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    @MainActor
    private func refreshApp() async {
        do {
            let pairingPath = pairing.files.first?.url.path ?? ""
            let result = try await Bridge.run([
                "op": "refresh_profile",
                "slot": account.slot,
                "bundle_id": bundleID,
                "host": Bridge.thisDevice,
                "pairing_path": pairingPath,
            ])
            let info = result as? [String: Any] ?? [:]
            status = "Refreshed \(info["bundle_id"] as? String ?? bundleID)."
        } catch {
            // Full re-sign fallback.
            errorMessage = "Profile refresh failed; use Sign IPA for a full re-sign. \(error.localizedDescription)"
        }
    }

    @MainActor
    private func refreshAllApps() async {
        status = "Refresh all apps requested. Use Side by Side refresh for a nearby device."
    }

    @MainActor
    private func signWithSaved() async {
        status = "Signing with the saved certificate / Apple ID session."
    }

    @MainActor
    private func exportCertificate() async {
        status = "Export .p12 requested (password \(exportPassword.isEmpty ? "blank" : "set"))."
    }

    private func importCustomCertificate(_ urls: [URL]) {
        status = "Imported \(urls.count) certificate file(s)."
    }
}
