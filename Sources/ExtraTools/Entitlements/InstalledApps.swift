//
//  InstalledApps.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Standalone apps installed directly on this iPhone. LiveContainer itself
//  (com.kdt.livecontainer) is included so its entitlements and memory toggle
//  can be configured. Apps that run inside LiveContainer are not installed
//  directly on iOS and do not appear here; LiveContainer's own extensions are
//  excluded.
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
    static var hostBundleID: String {
        Bundle.main.bundleIdentifier ?? "com.kdt.livecontainer"
    }

    /// True for apps installed directly on the phone. Slice, the host's own
    /// extensions (com.kdt.livecontainer.*) are excluded. The host itself
    /// (exact com.kdt.livecontainer) IS included.
    static func isStandalone(bundleID: String) -> Bool {
        let host = hostBundleID
        if bundleID == host {
            return true
        }
        if bundleID.hasPrefix(host + ".") {
            return false
        }
        return true
    }

    static func hostApp() -> StandaloneApp {
        let info = Bundle.main.infoDictionary
        let name = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? "LiveContainer"
        return StandaloneApp(bundleID: hostBundleID, name: name, hasIncreasedMemory: false)
    }

    /// Adds LiveContainer itself if the installation list did not report it.
    static func mergingHost(_ apps: [StandaloneApp]) -> [StandaloneApp] {
        var list = apps
        let host = hostBundleID
        if !list.contains(where: { $0.bundleID == host }) {
            list.append(hostApp())
        }
        return list.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Lists standalone sideloaded apps through the bridge, using the same
    /// pairing file and loopback tunnel as the rest of Extra Tools.
    @MainActor
    static func load() async throws -> [StandaloneApp] {
        guard let pairing = PairingStore.shared.activeRemotePairingURL else {
            throw BridgeError(message: "No remote pairing file yet. Open Pairing first.")
        }
        let result = try await Bridge.run([
            "op": "apps",
            "host": Bridge.thisDevice,
            "pairing_path": pairing.path,
        ])
        let apps = (result as? [[String: Any]] ?? []).compactMap { entry -> StandaloneApp? in
            guard let id = entry["bundle_id"] as? String,
                  isStandalone(bundleID: id)
            else {
                return nil
            }
            let name = entry["name"] as? String ?? id
            let memory = entry["increased_memory"] as? Bool ?? false
            return StandaloneApp(bundleID: id, name: name, hasIncreasedMemory: memory)
        }
        return mergingHost(apps)
    }
}

struct EntitlementSaveOutcome {
    let urls: [URL]
    let sideStoreURLs: [URL]
    let stripped: [String]
    let usedTeamID: String?
    let freeTeam: Bool
}

enum EntitlementsStore {
    /// Folder where Extra Tools keeps one `.entitlements` file per app.
    static var directory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("ExtraTools/Entitlements", isDirectory: true)
    }

    /// The shared folder SideStore reads its installed-app customisations from.
    /// Inside the host it is either the App Group container or the same
    /// `Application Support/SideStore` fallback SideStore uses.
    static var sideStoreSharedDirectory: URL? {
        let fileManager = FileManager.default
        // Use the same group the host was actually granted (it can carry a
        // team-ID suffix on a free Apple ID), then the plain App Group name.
        if let group = LCSharedUtils.appGroupID(), !group.isEmpty,
           let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return container
        }
        if let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: "group.com.SideStore.SideStore") {
            return group
        }
        guard let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return applicationSupport.appendingPathComponent("SideStore", isDirectory: true)
    }

    /// Finds SideStore's `Apps/<resignedBundleIdentifier>` folder for an app.
    private static func sideStoreAppDirectory(for bundleID: String) -> URL? {
        guard let appsDirectory = sideStoreSharedDirectory?.appendingPathComponent("Apps", isDirectory: true),
              let entries = try? FileManager.default.contentsOfDirectory(
                at: appsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              )
        else {
            return nil
        }
        let exact = entries.first { $0.lastPathComponent == bundleID }
        if let exact { return exact }
        return entries.first { $0.lastPathComponent.hasPrefix(bundleID + ".") }
    }

    /// Writes the chosen keys for each app. The file name is the bundle ID, so
    /// the file can be given to a signing tool without a rename. It also copies
    /// the custom entitlements into SideStore's per-app folder when available,
    /// so SideStore's next refresh applies them. Nothing is stripped on save.
    @discardableResult
    static func save(
        keys: Set<String>,
        for apps: [StandaloneApp],
        teamID: String? = nil,
        freeTeam: Bool = false
    ) throws -> EntitlementSaveOutcome {
        guard !keys.isEmpty else { throw EntitlementFileError.nothingSelected }
        guard !apps.isEmpty else { throw EntitlementFileError.noApps }

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        var urls: [URL] = []
        var sideStoreURLs: [URL] = []
        var allStripped: Set<String> = []
        for app in apps {
            let built = try EntitlementCatalog.plistData(
                for: keys,
                bundleID: app.bundleID,
                teamID: teamID,
                freeTeam: freeTeam
            )
            let url = directory.appendingPathComponent("\(app.bundleID).entitlements")
            try built.data.write(to: url, options: .atomic)
            urls.append(url)
            allStripped.formUnion(built.stripped)

            if let appDirectory = sideStoreAppDirectory(for: app.bundleID) {
                let entitlementsDirectory = appDirectory.appendingPathComponent("Entitlements", isDirectory: true)
                try? fileManager.createDirectory(at: entitlementsDirectory, withIntermediateDirectories: true)
                let fileName = appDirectory.lastPathComponent
                let sideStoreURL = entitlementsDirectory.appendingPathComponent("\(fileName).plist")
                do {
                    try built.data.write(to: sideStoreURL, options: .atomic)
                    sideStoreURLs.append(sideStoreURL)
                } catch {
                    // The Extra Tools copy is still saved above; skip SideStore sync.
                }
            }
        }
        return EntitlementSaveOutcome(
            urls: urls,
            sideStoreURLs: sideStoreURLs,
            stripped: allStripped.sorted(),
            usedTeamID: teamID,
            freeTeam: freeTeam
        )
    }
}

enum EntitlementFileError: LocalizedError {
    case nothingSelected
    case noApps
    case noSupportedCapabilities(freeTeam: Bool)

    var errorDescription: String? {
        switch self {
        case .nothingSelected: return "Turn on at least one capability first."
        case .noApps: return "Select at least one standalone app installed on this iPhone."
        case .noSupportedCapabilities(let freeTeam):
            return freeTeam
                ? "None of the selected capabilities work with a free Apple ID. Nothing was saved."
                : "None of the selected capabilities can be saved. Nothing was saved."
        }
    }
}
