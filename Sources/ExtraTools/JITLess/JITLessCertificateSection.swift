//
//  JITLessCertificateSection.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Instant fix for JIT-less mode. Apps inside LiveContainer need the
//  certificate that signed this app. Get it through the signed-in Apple ID,
//  from an external SideStore, or from a .p12 + .mobileprovision file pair.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ExtraToolsJITLessCertificateSection: View {
    /// Called after a certificate is stored, so the parent page can refresh.
    var onImported: () -> Void

    @State private var isBusy = false
    @State private var status: String?
    @State private var errorMessage: String?

    @State private var showsImporter = false
    @State private var showsPasswordPrompt = false
    @State private var password = ""
    @State private var pendingP12: Data?
    @State private var pendingName = ""
    @State private var pendingProfileTeam: String?

    private var allowedTypes: [UTType] {
        var types: [UTType] = []
        for ext in ["p12", "pfx", "mobileprovision"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        types.append(.data)
        return types
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    useAppleIDDefault()
                } label: {
                    Label("Use Apple ID (default)", systemImage: "person.crop.circle")
                }
                .disabled(isBusy)

                Button {
                    openExternalSideStoreImport()
                } label: {
                    Label("Import from external SideStore", systemImage: "arrow.up.forward.app")
                }
                .disabled(isBusy)

                Button {
                    errorMessage = nil
                    status = nil
                    showsImporter = true
                } label: {
                    Label("Choose .p12 and .mobileprovision files", systemImage: "folder")
                }
                .disabled(isBusy)

                if let status {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
            .fileImporter(
                isPresented: $showsImporter,
                allowedContentTypes: allowedTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    handleFiles(urls)
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .alert("Certificate password", isPresented: $showsPasswordPrompt) {
                SecureField("Password", text: $password)
                Button("Import") { finishFileImport() }
                Button("Cancel", role: .cancel) { clearPending() }
            } message: {
                Text("Enter the password for \(pendingName).")
            }
        } header: {
            Text("Instant fix: JIT-less certificate")
        } footer: {
            Text("Apps inside LiveContainer need the certificate that signed this app to open in JIT-less mode. Get it with your Apple ID, from an external SideStore, or from a .p12 and .mobileprovision file pair.")
        }
    }

    // MARK: - Apple ID default

    /// Reuses the Apple ID's existing certificate, requesting one only when
    /// there is none. Nothing is ever revoked from here.
    private func useAppleIDDefault() {
        isBusy = true
        errorMessage = nil
        status = "Getting the certificate…"
        Task { @MainActor in
            defer { isBusy = false }
            do {
                let password = UUID().uuidString
                let files = try await SigningService.exportCertificate(password: password, interactive: false)
                defer { SigningService.clearExport() }
                let data = try Data(contentsOf: files[0])
                if let problem = storeCertificate(data, password: password, profileTeam: nil) {
                    throw BridgeError(message: problem)
                }
                status = "Certificate imported. Run the JIT-less test to confirm it matches the one that signed this app."
                onImported()
            } catch {
                status = nil
                errorMessage = error.localizedDescription
                    + "\nIf your account is at its certificate limit, use Export .p12 in Extra Tools › Signing, which asks before revoking."
            }
        }
    }

    // MARK: - External SideStore

    private func openExternalSideStoreImport() {
        errorMessage = nil
        status = nil
        let template = "livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29"
        guard let url = URL(string: "sidestore://certificate?callback_template=\(template)") else {
            errorMessage = "Could not build the SideStore link."
            return
        }
        UIApplication.shared.open(url) { success in
            if !success {
                errorMessage = "Could not open SideStore. Export the certificate from SideStore and import the files instead."
            }
        }
    }

    // MARK: - Files

    private func handleFiles(_ urls: [URL]) {
        errorMessage = nil
        status = nil

        guard let p12URL = urls.first(where: { ["p12", "pfx"].contains($0.pathExtension.lowercased()) }) else {
            errorMessage = "Choose a .p12 certificate file. Add its .mobileprovision file too if you have it."
            return
        }
        let p12Scoped = p12URL.startAccessingSecurityScopedResource()
        defer {
            if p12Scoped { p12URL.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: p12URL) else {
            errorMessage = "The .p12 file could not be read."
            return
        }

        var profileTeam: String?
        if let profileURL = urls.first(where: { $0.pathExtension.lowercased() == "mobileprovision" }) {
            let profileScoped = profileURL.startAccessingSecurityScopedResource()
            defer {
                if profileScoped { profileURL.stopAccessingSecurityScopedResource() }
            }
            do {
                let profileData = try Data(contentsOf: profileURL)
                let report = try EntitlementsInspector.inspect(data: profileData, name: profileURL.lastPathComponent)
                profileTeam = report.teamIdentifier
            } catch {
                errorMessage = "The .mobileprovision file could not be read: \(error.localizedDescription)"
                return
            }
        }

        pendingP12 = data
        pendingName = p12URL.lastPathComponent
        pendingProfileTeam = profileTeam
        password = ""
        showsPasswordPrompt = true
    }

    private func finishFileImport() {
        let data = pendingP12
        let enteredPassword = password
        let profileTeam = pendingProfileTeam
        clearPending()

        guard let data else {
            errorMessage = "Choose a .p12 file first."
            return
        }
        if let problem = storeCertificate(data, password: enteredPassword, profileTeam: profileTeam) {
            errorMessage = problem
            status = nil
        } else {
            errorMessage = nil
            status = "Certificate imported. JIT-less mode should work now."
            onImported()
        }
    }

    private func clearPending() {
        pendingP12 = nil
        pendingName = ""
        pendingProfileTeam = nil
        password = ""
    }

    // MARK: - Store

    private func storeCertificate(_ data: Data, password: String, profileTeam: String?) -> String? {
        guard let certTeam = LCUtils.getCertTeamId(withKeyData: data, password: password), !certTeam.isEmpty else {
            return "The certificate could not be opened. Check the password."
        }
        if let hostTeam = LCSharedUtils.teamIdentifier(), !hostTeam.isEmpty, certTeam != hostTeam {
            return "This certificate belongs to team \(certTeam), but this app is signed by team \(hostTeam). Import the certificate that signed this app."
        }
        if let profileTeam, !profileTeam.isEmpty, profileTeam != certTeam {
            return "The .mobileprovision team \(profileTeam) does not match the certificate team \(certTeam)."
        }

        LCUtils.appGroupUserDefault.set(data, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(password, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(Date(), forKey: "LCCertificateUpdateDate")
        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
        return nil
    }
}
