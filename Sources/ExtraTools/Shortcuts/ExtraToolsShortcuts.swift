//
//  ExtraToolsShortcuts.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  The framework side of the Shortcuts actions. The intents themselves live in
//  the host app target (Sources/ExtraToolsHost), because iOS only reads an
//  AppShortcutsProvider from the app. The host must not link this framework
//  (guest apps run in the same process), so it finds this class by name.
//

import Foundation

/// Keep the names and the signature identical to the copy in ExtraToolsHost.
@objc(ExtraToolsIntentRunning)
protocol ExtraToolsIntentRunning {
    @objc(runAction:argument:completion:)
    static func run(action: String, argument: String, completion: @escaping (String?, String?) -> Void)
}

@objc(ExtraToolsIntentRunner)
final class ExtraToolsIntentRunner: NSObject, ExtraToolsIntentRunning {
    @objc(runAction:argument:completion:)
    static func run(action: String, argument: String, completion: @escaping (String?, String?) -> Void) {
        Task { @MainActor in
            do {
                completion(try await execute(action, argument: argument), nil)
            } catch {
                completion(nil, error.localizedDescription)
            }
        }
    }

    @MainActor
    private static func execute(_ action: String, argument: String) async throws -> String {
        switch action {
        case "signIPA":
            let url = URL(fileURLWithPath: argument)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw BridgeError(message: "Extra Tools cannot read an .ipa at \(url.path).")
            }
            try SigningService.importIPA(url)
            return try await SigningService.signAndInstall(interactive: false)
        case "refreshApp":
            return try await SigningService.refresh(bundleID: argument)
        case "refreshAll":
            return try await SigningService.refreshAll()
        case "signWithSaved":
            return try await SigningService.signAndInstall(interactive: false)
        default:
            throw BridgeError(message: "Unknown Extra Tools action: \(action).")
        }
    }
}
