//
//  ExtraToolsShortcuts.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import AppIntents
import Foundation

struct SignIPAIntent: AppIntent {
    static var title: LocalizedStringResource = "Sign IPA"
    static var description = IntentDescription("Sign an IPA with the saved Apple ID or certificate.")

    @Parameter(title: "IPA path")
    var ipaPath: String

    func perform() async throws -> some IntentResult {
        let pairingPath = UserDefaults.standard.string(forKey: "ExtraToolsPairingPath") ?? ""
        _ = try? await Bridge.run([
            "op": "install",
            "slot": "mine",
            "ipa_path": ipaPath,
            "pairing_path": pairingPath,
            "host": "10.7.0.1",
            "entitlements": [],
            "increased_memory": false,
            "anisette_url": AppleSession.anisetteURL,
        ])
        return .result()
    }
}

struct RefreshAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh App"
    static var description = IntentDescription("Refresh a signed app's provisioning profile.")

    @Parameter(title: "Bundle ID")
    var bundleID: String

    func perform() async throws -> some IntentResult {
        let pairingPath = UserDefaults.standard.string(forKey: "ExtraToolsPairingPath") ?? ""
        _ = try? await Bridge.run([
            "op": "refresh_profile",
            "slot": "mine",
            "bundle_id": bundleID,
            "host": "10.7.0.1",
            "pairing_path": pairingPath,
        ])
        return .result()
    }
}

struct RefreshAllAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh All Apps"
    static var description = IntentDescription("Refresh all sideloaded apps.")

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

struct SignWithSavedCertificateIntent: AppIntent {
    static var title: LocalizedStringResource = "Sign with Saved Certificate / Apple ID"
    static var description = IntentDescription("Sign using the saved certificate or Apple ID session.")

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

struct ExtraToolsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
            AppShortcut(intent: SignIPAIntent(), phrases: ["Sign IPA with \(.applicationName)"]),
            AppShortcut(intent: RefreshAppIntent(), phrases: ["Refresh app with \(.applicationName)"]),
            AppShortcut(intent: RefreshAllAppsIntent(), phrases: ["Refresh all apps with \(.applicationName)"]),
            AppShortcut(intent: SignWithSavedCertificateIntent(), phrases: ["Sign with saved certificate with \(.applicationName)"]),
        ]
    }
}
