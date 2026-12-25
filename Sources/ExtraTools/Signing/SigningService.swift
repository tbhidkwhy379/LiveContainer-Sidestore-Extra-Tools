//
//  SigningService.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Signing, refresh and certificate export, shared by the Signing tab, JIT-less
//  setup, Side by Side and Shortcuts. Every call either does the work or throws.
//

import Foundation
import Security

struct ExtraToolsExportedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

@MainActor
enum SigningService {
    nonisolated static let sourceKey = "ExtraToolsSigningSource"
    nonisolated static let entitlementsKey = "ExtraToolsSelectedEntitlements"

    private nonisolated static let keychainService = "com.kdt.livecontainer.extratools.custom-certificate"

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExtraTools/Signing", isDirectory: true)
    }

    /// The last IPA picked, so it can be signed again.
    private static var savedIPA: URL { folder.appendingPathComponent("last.ipa") }
    private static var p12File: URL { folder.appendingPathComponent("custom.p12") }
    private static var profileFile: URL { folder.appendingPathComponent("custom.mobileprovision") }
    private static var exportFolder: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtraTools/CertificateExport", isDirectory: true)
    }

    static var hasCustomCertificate: Bool {
        FileManager.default.fileExists(atPath: p12File.path)
            && FileManager.default.fileExists(atPath: profileFile.path)
    }

    private static var source: SigningSource {
        SigningSource(rawValue: UserDefaults.standard.string(forKey: sourceKey) ?? "") ?? .appleID
    }

    // MARK: - Prerequisites

    private static func pairingPath() throws -> String {
        guard let url = PairingStore.shared.activeRemotePairingURL else {
            throw BridgeError(message: "No remote pairing file. Set one up in Extra Tools › Pairing.")
        }
        return url.path
    }

    /// The "mine" session, restored from the Keychain when this launch has not
    /// done so yet.
    private static func appleSession() async throws -> AppleSession {
        let session = AppleSession.mine
        await session.restoreIfNeeded()
        while session.isRestoring {
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        guard session.hasActiveSession else {
            throw BridgeError(message: session.error
                ?? "Sign in with your Apple ID in Extra Tools › Signing first.")
        }
        return session
    }

    /// Without `interactive` there is nobody to answer a question from the
    /// bridge, so every question is declined and no certificate is revoked.
    private static func run(_ request: [String: Any], interactive: Bool) async throws -> [String: Any] {
        let answer: @Sendable ([String: Any]) -> String
        if interactive {
            answer = { BridgePrompter.shared.handle($0) }
        } else {
            answer = { _ in "" }
        }
        let result = try await Bridge.run(request, onEvent: answer)
        guard let info = result as? [String: Any] else {
            throw BridgeError(message: "The bridge returned an unexpected reply.")
        }
        return info
    }

    // MARK: - Sign and install

    /// Copies a picked IPA into the app while its security-scoped access is held.
    static func importIPA(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if url.standardizedFileURL == savedIPA.standardizedFileURL { return }
        try replace(savedIPA, withCopyOf: url)
    }

    static func signAndInstall(interactive: Bool) async throws -> String {
        guard FileManager.default.fileExists(atPath: savedIPA.path) else {
            throw BridgeError(message: "No saved .ipa yet. Choose one with Sign IPA first.")
        }
        var request: [String: Any] = [
            "ipa_path": savedIPA.path,
            "pairing_path": try pairingPath(),
            "host": Bridge.thisDevice,
            "entitlements": UserDefaults.standard.stringArray(forKey: entitlementsKey) ?? [],
        ]

        switch source {
        case .appleID:
            let session = try await appleSession()
            request["op"] = "install"
            request["slot"] = session.slot
            request["increased_memory"] = false
            request["anisette_url"] = AppleSession.anisetteURL
        case .customCertificate:
            guard hasCustomCertificate else {
                throw BridgeError(message: "Import a .p12 and .mobileprovision first.")
            }
            request["op"] = "install_custom"
            request["p12_path"] = p12File.path
            request["profile_path"] = profileFile.path
            request["password"] = loadCertificatePassword()
        }

        BackgroundKeepAlive.shared.begin("signing")
        defer { BackgroundKeepAlive.shared.end("signing") }

        let info = try await run(request, interactive: interactive)
        guard let bundleID = info["bundle_id"] as? String else {
            throw BridgeError(message: "The bridge returned no bundle identifier.")
        }
        var lines = ["Signed and installed \(bundleID)."]
        let report = info["entitlement_report"] as? [String: Any]
        for item in report?["unsupported"] as? [[String: Any]] ?? [] {
            let key = item["key"] as? String ?? "entitlement"
            let reason = item["reason"] as? String ?? "not granted"
            lines.append("Not applied: \(key) (\(reason)).")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Refresh

    static func refresh(bundleID: String) async throws -> String {
        let session = try await appleSession()
        let info = try await run([
            "op": "refresh_profile",
            "slot": session.slot,
            "bundle_id": bundleID,
            "host": Bridge.thisDevice,
            "pairing_path": try pairingPath(),
        ], interactive: false)
        return "Refreshed \(info["bundle_id"] as? String ?? bundleID)."
    }

    static func refreshAll() async throws -> String {
        let session = try await appleSession()
        let info = try await run([
            "op": "refresh_all",
            "slot": session.slot,
            "host": Bridge.thisDevice,
            "pairing_path": try pairingPath(),
        ], interactive: false)
        let refreshed = info["refreshed"] as? [String] ?? []
        let failed = info["failed"] as? [[String: Any]] ?? []
        if !failed.isEmpty {
            let details = failed.map {
                "\($0["bundle_id"] as? String ?? "?"): \($0["error"] as? String ?? "unknown error")"
            }.joined(separator: "; ")
            throw BridgeError(message: "Refreshed \(refreshed.count) of \(refreshed.count + failed.count) App IDs. Failed: \(details)")
        }
        guard !refreshed.isEmpty else {
            throw BridgeError(message: "Nothing was refreshed.")
        }
        return "Refreshed \(refreshed.count) App ID profile(s): \(refreshed.joined(separator: ", "))."
    }

    // MARK: - Certificates

    /// Writes the Apple ID's certificate (and the matching profile, if there is
    /// one) to a temporary folder. Call `clearExport` when done with the files.
    static func exportCertificate(password: String, interactive: Bool) async throws -> [URL] {
        let session = try await appleSession()
        clearExport()
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
        let p12 = exportFolder.appendingPathComponent("certificate.p12")
        let profile = exportFolder.appendingPathComponent("certificate.mobileprovision")
        let info = try await run([
            "op": "export_certificate",
            "slot": session.slot,
            "password": password,
            "out_path": p12.path,
            "profile_out_path": profile.path,
        ], interactive: interactive)
        return info["profile"] as? Bool == true ? [p12, profile] : [p12]
    }

    static func clearExport() {
        try? FileManager.default.removeItem(at: exportFolder)
    }

    /// Saves a custom certificate only after the bridge has opened both files.
    static func importCertificate(_ urls: [URL], password: String) async throws -> String {
        guard
            let p12 = urls.first(where: { ["p12", "pfx"].contains($0.pathExtension.lowercased()) }),
            let profile = urls.first(where: { $0.pathExtension.lowercased() == "mobileprovision" })
        else {
            throw BridgeError(message: "Select both files together: the .p12 and its .mobileprovision.")
        }

        let stagedP12 = folder.appendingPathComponent("incoming.p12")
        let stagedProfile = folder.appendingPathComponent("incoming.mobileprovision")
        defer {
            try? FileManager.default.removeItem(at: stagedP12)
            try? FileManager.default.removeItem(at: stagedProfile)
        }
        for (picked, staged) in [(p12, stagedP12), (profile, stagedProfile)] {
            let scoped = picked.startAccessingSecurityScopedResource()
            defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
            try replace(staged, withCopyOf: picked)
        }

        let info = try await run([
            "op": "check_certificate",
            "p12_path": stagedP12.path,
            "password": password,
            "profile_path": stagedProfile.path,
        ], interactive: false)

        try saveCertificatePassword(password)
        try replace(p12File, withCopyOf: stagedP12)
        try replace(profileFile, withCopyOf: stagedProfile)

        var message = "Saved the certificate for team \(info["team_id"] as? String ?? "?")."
        if let seconds = info["expires"] as? NSNumber {
            let date = Date(timeIntervalSince1970: seconds.doubleValue)
            message += " The profile expires \(date.formatted(date: .abbreviated, time: .omitted))."
        }
        return message
    }

    private static func replace(_ destination: URL, withCopyOf source: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copy first, so a failed copy leaves the old file in place.
        let temporary = destination.appendingPathExtension("part")
        try? files.removeItem(at: temporary)
        try files.copyItem(at: source, to: temporary)
        try? files.removeItem(at: destination)
        try files.moveItem(at: temporary, to: destination)
    }

    // MARK: - Certificate password (Keychain)

    private static var passwordQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
        ]
    }

    private static func saveCertificatePassword(_ password: String) throws {
        SecItemDelete(passwordQuery as CFDictionary)
        // A blank password needs no item.
        guard !password.isEmpty else { return }
        var item = passwordQuery
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw BridgeError(message: "The Keychain refused the certificate password (error \(status)).")
        }
    }

    private static func loadCertificatePassword() -> String {
        var query = passwordQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
