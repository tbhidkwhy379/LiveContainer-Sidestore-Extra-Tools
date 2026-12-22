//
//  InstalledApps.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  The apps this host already contains. Extra Tools reads the same folders the
//  host reads, so the selector shows real sideloaded apps with their bundle ID,
//  version and container. Nothing here invents an app or a signing identity.
//

import Foundation

struct HostedApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let version: String
    let containerID: String?

    var id: String { bundleID }

    var detail: String {
        if let containerID, !containerID.isEmpty {
            return "v\(version) · container \(containerID.prefix(8))"
        }
        return "v\(version)"
    }
}

enum HostedAppsCatalog {
    /// Reads every `*.app` folder under the host's private Applications folder
    /// and under the shared app group folder. The same bundle ID is listed once.
    static func load() -> [HostedApp] {
        let fileManager = FileManager.default
        // Without an app group both paths are the same folder: scan it once.
        var roots: [URL] = [LCPath.bundlePath]
        if LCPath.lcGroupBundlePath.path != LCPath.bundlePath.path {
            roots.append(LCPath.lcGroupBundlePath)
        }

        var found: [String: HostedApp] = [:]
        for root in roots {
            guard let entries = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for entry in entries where entry.pathExtension == "app" {
                guard let info = NSDictionary(contentsOfFile: entry.appendingPathComponent("Info.plist").path) as? [String: Any],
                      let bundleID = info["CFBundleIdentifier"] as? String,
                      !bundleID.hasPrefix("com.apple.")
                else {
                    continue
                }

                let name = (info["CFBundleDisplayName"] as? String)
                    ?? (info["CFBundleName"] as? String)
                    ?? bundleID
                let version = (info["CFBundleShortVersionString"] as? String) ?? "—"
                let appInfo = NSDictionary(contentsOfFile: entry.appendingPathComponent("LCAppInfo.plist").path) as? [String: Any]
                let container = appInfo?["LCDataUUID"] as? String

                found[bundleID] = HostedApp(
                    bundleID: bundleID,
                    name: name,
                    version: version,
                    containerID: container
                )
            }
        }

        return found.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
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
    static func save(keys: Set<String>, for apps: [HostedApp]) throws -> [URL] {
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
        case .noApps: return "Select at least one sideloaded app."
        }
    }
}
