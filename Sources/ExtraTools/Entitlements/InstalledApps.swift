//
//  InstalledApps.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Standalone apps installed directly on this iPhone. Apps that run inside
//  LiveContainer are not listed and do not get custom entitlements; the host
//  process and LiveContainer itself manage them.
//

import Foundation

struct StandaloneApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let hasIncreasedMemory: Bool

    var id: String { bundleID }

    var detail: String {
        hasIncreasedMemory ? "Increased memory: on" : "Increased memory: off"
    }
}

enum StandaloneAppsCatalog {
    /// True only for apps installed directly on the phone. Slice, the host
    /// itself and its app extensions are excluded so entitlements are never
    /// requested for apps that run inside LiveContainer.
    static func isStandalone(bundleID: String) -> Bool {
        let host = Bundle.main.bundleIdentifier ?? "com.kdt.livecontainer"
        if bundleID == host || bundleID.hasPrefix(host + ".") {
            return false
        }
        return true
    }

    /// Lists standalone sideloaded apps through the bridge, using the same
    /// pairing file and loopback tunnel as the rest of Extra Tools.
    @MainActor
    static func load() async throws -> [StandaloneApp] {
        guard let pairing = PairingStore.shared.url(for: .remoteRP) else {
            throw BridgeError(message: "No remote pairing file yet. Open Pairing first.")
        }
        let result = try await Bridge.run([
            "op": "apps",
            "host": Bridge.thisDevice,
            "pairing_path": pairing.path,
        ])
        return (result as? [[String: Any]] ?? []).compactMap { entry in
            guard let id = entry["bundle_id"] as? String,
                  isStandalone(bundleID: id)
            else {
                return nil
            }
            let name = entry["name"] as? String ?? id
            let memory = entry["increased_memory"] as? Bool ?? false
            return StandaloneApp(bundleID: id, name: name, hasIncreasedMemory: memory)
        }
    }
}

enum EntitlementsStore {
    /// Folder where Extra Tools keeps one `.entitlements` file per app.
    static var directory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("ExtraTools/Entitlements", isDirectory: true)
    }

    /// Writes the chosen keys for each app. The file name is the bundle ID, so
    /// the file can be given to a signing tool without a rename.
    @discardableResult
    static func save(keys: Set<String>, for apps: [StandaloneApp]) throws -> [URL] {
        guard !keys.isEmpty else { throw EntitlementFileError.nothingSelected }
        guard !apps.isEmpty else { throw EntitlementFileError.noApps }

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let data = try EntitlementCatalog.plistData(for: keys)
        var urls: [URL] = []
        for app in apps {
            let url = directory.appendingPathComponent("\(app.bundleID).entitlements")
            try data.write(to: url, options: .atomic)
            urls.append(url)
        }
        return urls
    }
}

enum EntitlementFileError: LocalizedError {
    case nothingSelected
    case noApps

    var errorDescription: String? {
        switch self {
        case .nothingSelected: return "Turn on at least one capability first."
        case .noApps: return "Select at least one standalone app installed on this iPhone."
        }
    }
}
