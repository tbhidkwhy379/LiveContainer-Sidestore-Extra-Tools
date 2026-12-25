//
//  SigningView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI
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
    private enum ImportKind {
        case ipa
        case certificate
    }

    @ObservedObject private var account = AppleSession.mine
    @AppStorage(SigningService.sourceKey) private var source: SigningSource = .appleID

    @State private var importKind = ImportKind.ipa
    @State private var showsImporter = false
    @State private var bundleID = ""
    @State private var certificatePassword = ""
    @State private var exportPassword = ""
    @State private var hasCustomCertificate = false
    @State private var isBusy = false
    @State private var status: String?
    @State private var errorMessage: String?
    @State private var exported: ExtraToolsExportedFiles?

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
        // One importer: SwiftUI keeps only one of two on the same view.
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: allowedTypes,
            allowsMultipleSelection: importKind == .certificate
        ) { result in
            switch result {
            case .success(let urls):
                handleImport(urls)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $exported, onDismiss: { SigningService.clearExport() }) { files in
            ExtraToolsShareSheet(items: files.urls)
        }
        .alert("Signing", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear { hasCustomCertificate = SigningService.hasCustomCertificate }
        .task { await account.restoreIfNeeded() }
    }

    private var allowedTypes: [UTType] {
        switch importKind {
        case .ipa:
            return [UTType(filenameExtension: "ipa") ?? .data]
        case .certificate:
            return [UTType(filenameExtension: "p12") ?? .data,
                    UTType(filenameExtension: "mobileprovision") ?? .data,
                    .data]
        }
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
                    tint: .orange,
                    isEnabled: !isBusy
                ) {
                    importKind = .certificate
                    showsImporter = true
                }
                Text(hasCustomCertificate
                     ? "A certificate is saved. Enter the password before importing a replacement."
                     : "Enter the password first, then select both files together. A blank password is allowed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                    tint: .orange,
                    isEnabled: !isBusy
                ) {
                    importKind = .ipa
                    showsImporter = true
                }

                ExtraToolsPrimaryButton(
                    title: "Refresh App",
                    systemImage: "arrow.clockwise",
                    tint: .orange,
                    isEnabled: !isBusy && !bundleID.isEmpty
                ) {
                    let id = bundleID
                    perform {
                        try requireAppleIDSource()
                        return try await SigningService.refresh(bundleID: id)
                    }
                }

                ExtraToolsPrimaryButton(
                    title: "Refresh All Apps",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange,
                    isEnabled: !isBusy
                ) {
                    perform {
                        try requireAppleIDSource()
                        return try await SigningService.refreshAll()
                    }
                }

                ExtraToolsPrimaryButton(
                    title: "Sign with Saved Certificate / Apple ID",
                    systemImage: "checkmark.seal",
                    tint: .orange,
                    isEnabled: !isBusy
                ) {
                    perform { try await SigningService.signAndInstall(interactive: true) }
                }

                if isBusy {
                    ProgressView("Working…")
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
                    isEnabled: account.hasActiveSession && !isBusy
                ) {
                    let password = exportPassword
                    perform {
                        let urls = try await SigningService.exportCertificate(password: password, interactive: true)
                        exported = ExtraToolsExportedFiles(urls: urls)
                        return urls.count > 1
                            ? "Exported the .p12 and .mobileprovision."
                            : "Exported the .p12. There is no matching .mobileprovision yet; sign an app first."
                    }
                }
                Text("Exports the Apple ID certificate, plus the profile of the last app signed when it matches.")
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
                Text("The Apple session token and a custom certificate password stay in the iOS Keychain. A certificate is revoked only when you choose one. Exported certificates never include an Apple ID password.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Actions

    private func handleImport(_ urls: [URL]) {
        switch importKind {
        case .ipa:
            guard let url = urls.first else { return }
            do {
                try SigningService.importIPA(url)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            perform { try await SigningService.signAndInstall(interactive: true) }
        case .certificate:
            let password = certificatePassword
            perform {
                let message = try await SigningService.importCertificate(urls, password: password)
                hasCustomCertificate = SigningService.hasCustomCertificate
                return message
            }
        }
    }

    private func requireAppleIDSource() throws {
        guard source == .appleID else {
            throw BridgeError(message: "Refreshing needs the Apple ID source. With a custom certificate, use Sign with Saved to sign again.")
        }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> String) {
        guard !isBusy else { return }
        isBusy = true
        status = nil
        Task { @MainActor in
            defer { isBusy = false }
            do {
                status = try await work()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
