//
//  EntitlementsInspector.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Reads an entitlements property list, or the plist inside a provisioning
//  profile. Everything stays on the device.
//

import Foundation

struct EntitlementRow: Identifiable, Hashable {
    let key: String
    /// False only when the file sets the key to boolean `false`.
    let isEnabled: Bool
    var id: String { key }
}

struct EntitlementReport {
    let rows: [EntitlementRow]
    let teamIdentifier: String?
    let expiry: String?
    let sourceName: String
}

enum EntitlementsInspectorError: LocalizedError {
    case unreadable
    case noEntitlements

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "The file could not be read."
        case .noEntitlements:
            return "No entitlements were found. Choose a provisioning profile, an .entitlements file or a plist with an Entitlements key."
        }
    }
}

enum EntitlementsInspector {
    static func inspect(fileAt url: URL) throws -> EntitlementReport {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer {
            if needsScope { url.stopAccessingSecurityScopedResource() }
        }

        guard let data = try? Data(contentsOf: url) else {
            throw EntitlementsInspectorError.unreadable
        }

        return try inspect(data: data, name: url.lastPathComponent)
    }

    static func inspect(data: Data, name: String) throws -> EntitlementReport {
        guard let plistData = extractPlist(from: data) ?? (isPlist(data) ? data : nil) else {
            throw EntitlementsInspectorError.unreadable
        }

        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: &format),
              let dictionary = plist as? [String: Any]
        else {
            throw EntitlementsInspectorError.unreadable
        }

        let entitlements = (dictionary["Entitlements"] as? [String: Any]) ?? dictionary
        let rows = entitlements.keys.sorted().map { key in
            EntitlementRow(key: key, isEnabled: (entitlements[key] as? Bool) != false)
        }

        let team = (dictionary["TeamIdentifier"] as? [String])?.first
            ?? (entitlements["com.apple.developer.team-identifier"] as? String)

        var expiry: String?
        if let date = dictionary["ExpirationDate"] as? Date {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            expiry = formatter.string(from: date)
        }

        guard !rows.isEmpty else {
            throw EntitlementsInspectorError.noEntitlements
        }

        return EntitlementReport(
            rows: rows,
            teamIdentifier: team,
            expiry: expiry,
            sourceName: name
        )
    }

    // MARK: - Helpers

    private static func isPlist(_ data: Data) -> Bool {
        if data.starts(with: Data("<?xml".utf8)) || data.starts(with: Data("bplist".utf8)) {
            return true
        }
        return false
    }

    /// A provisioning profile is a CMS blob with an XML property list inside.
    private static func extractPlist(from data: Data) -> Data? {
        let open = Data("<?xml".utf8)
        let close = Data("</plist>".utf8)
        guard let start = data.range(of: open)?.lowerBound,
              let endRange = data.range(of: close, in: start..<data.endIndex)
        else {
            return nil
        }
        return data.subdata(in: start..<endRange.upperBound)
    }
}
