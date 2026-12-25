//
//  ExtraToolsAppShortcuts.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Compiled into the LiveContainer app target, so the Shortcuts app can see
//  these actions. Nothing here may link LiveContainerSwiftUI: the work is done
//  by ExtraToolsIntentRunner, found by name once the framework is loaded.
//

import AppIntents
import Foundation

/// Keep the names and the signature identical to the copy in the framework.
@objc(ExtraToolsIntentRunning)
protocol ExtraToolsIntentRunning {
    @objc(runAction:argument:completion:)
    static func run(action: String, argument: String, completion: @escaping (String?, String?) -> Void)
}

/// Shows the real reason in Shortcuts instead of a generic failure.
struct ExtraToolsIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

@MainActor
private func runExtraTools(_ action: String, argument: String = "") async throws -> IntentDialog {
    // The app loads the framework during launch, so give it a moment. It is
    // never loaded from here: the process may be running a guest app.
    var found: ExtraToolsIntentRunning.Type?
    for _ in 0..<50 {
        found = NSClassFromString("ExtraToolsIntentRunner") as? ExtraToolsIntentRunning.Type
        if found != nil { break }
        try await Task.sleep(nanoseconds: 200_000_000)
    }
    guard let runner = found else {
        throw ExtraToolsIntentError(message: "Extra Tools is not loaded. Close any app running inside LiveContainer, open LiveContainer and try again.")
    }

    let message: String = try await withCheckedThrowingContinuation { continuation in
        runner.run(action: action, argument: argument) { reply, failure in
            if let reply {
                continuation.resume(returning: reply)
            } else {
                continuation.resume(throwing: ExtraToolsIntentError(message: failure ?? "Unknown error."))
            }
        }
    }
    return IntentDialog(stringLiteral: message)
}

struct SignIPAIntent: AppIntent {
    static var title: LocalizedStringResource = "Sign IPA"
    static var description = IntentDescription("Sign an IPA with the saved Apple ID or certificate.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "IPA path")
    var ipaPath: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dialog = try await runExtraTools("signIPA", argument: ipaPath)
        return .result(dialog: dialog)
    }
}

struct RefreshAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh App"
    static var description = IntentDescription("Refresh a signed app's provisioning profile.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Bundle ID")
    var bundleID: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dialog = try await runExtraTools("refreshApp", argument: bundleID)
        return .result(dialog: dialog)
    }
}

struct RefreshAllAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh All Apps"
    static var description = IntentDescription("Refresh all sideloaded apps.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dialog = try await runExtraTools("refreshAll")
        return .result(dialog: dialog)
    }
}

struct SignWithSavedCertificateIntent: AppIntent {
    static var title: LocalizedStringResource = "Sign with Saved Certificate / Apple ID"
    static var description = IntentDescription("Sign the last chosen IPA again with the saved certificate or Apple ID.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dialog = try await runExtraTools("signWithSaved")
        return .result(dialog: dialog)
    }
}

struct ExtraToolsShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SignIPAIntent(),
            phrases: ["Sign IPA with \(.applicationName)"],
            shortTitle: "Sign IPA",
            systemImageName: "signature"
        )
        AppShortcut(
            intent: RefreshAppIntent(),
            phrases: ["Refresh app with \(.applicationName)"],
            shortTitle: "Refresh App",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: RefreshAllAppsIntent(),
            phrases: ["Refresh all apps with \(.applicationName)"],
            shortTitle: "Refresh All Apps",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: SignWithSavedCertificateIntent(),
            phrases: ["Sign with saved certificate with \(.applicationName)"],
            shortTitle: "Sign with Saved",
            systemImageName: "checkmark.seal"
        )
    }
}
