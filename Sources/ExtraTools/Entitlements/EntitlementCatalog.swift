//
//  EntitlementCatalog.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  The capabilities a sideloaded app can ask for. Each row is a real
//  entitlement key. Extra Tools writes the chosen set as an `.entitlements`
//  property list that can be applied when the app is signed again.
//

import Foundation

struct EntitlementCapability: Identifiable, Hashable {
    let key: String
    let title: String
    let detail: String
    let group: String
    let needsPaidTeam: Bool

    var id: String { key }
}

enum EntitlementCatalog {
    static let all: [EntitlementCapability] = [
        EntitlementCapability(
            key: "com.apple.developer.kernel.increased-memory-limit",
            title: "Increased Memory Limit",
            detail: "Gives the app a higher memory limit than the default for its device class. Works with a free Apple ID: enable it on the App ID, then sign the app again.",
            group: "Memory",
            needsPaidTeam: false
        ),
        EntitlementCapability(
            key: "com.apple.developer.kernel.increased-debugging-memory-limit",
            title: "Increased Debugging Memory Limit",
            detail: "Raises the memory limit while a debugger is attached.",
            group: "Memory",
            needsPaidTeam: true
        ),
        EntitlementCapability(
            key: "com.apple.developer.kernel.extended-virtual-addressing",
            title: "Extended Virtual Addressing",
            detail: "Lets the app use a wider virtual address space on 64-bit devices.",
            group: "Memory",
            needsPaidTeam: true
        ),
        EntitlementCapability(
            key: "com.apple.developer.game-center",
            title: "Game Center",
            detail: "Turns on Game Center, leaderboards and achievements.",
            group: "Apple services",
            needsPaidTeam: false
        ),
        EntitlementCapability(
            key: "com.apple.developer.healthkit",
            title: "HealthKit",
            detail: "Access to read and write health data.",
            group: "Apple services",
            needsPaidTeam: false
        ),
        EntitlementCapability(
            key: "com.apple.developer.homekit",
            title: "HomeKit",
            detail: "Access to HomeKit accessories and scenes.",
            group: "Apple services",
            needsPaidTeam: false
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.multipath",
            title: "Multipath Networking",
            detail: "Uses Wi-Fi and cellular together when the app sends data.",
            group: "Network",
            needsPaidTeam: false
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.wifi-info",
            title: "Wi-Fi Info",
            detail: "Reads the name of the current Wi-Fi network.",
            group: "Network",
            needsPaidTeam: false
        ),
        EntitlementCapability(
            key: "get-task-allow",
            title: "Debugging",
            detail: "Allows a debugger to attach to the app.",
            group: "Developer",
            needsPaidTeam: false
        ),
    ]

    static let groups: [String] = {
        var seen: [String] = []
        for capability in all where !seen.contains(capability.group) {
            seen.append(capability.group)
        }
        return seen
    }()

    static func capability(forKey key: String) -> EntitlementCapability? {
        all.first { $0.key == key }
    }

    /// Builds an `.entitlements` property list from the chosen keys.
    static func plistData(for keys: Set<String>) throws -> Data {
        var dictionary: [String: Any] = [:]
        for key in keys.sorted() {
            dictionary[key] = true
        }
        return try PropertyListSerialization.data(
            fromPropertyList: dictionary,
            format: .xml,
            options: 0
        )
    }

    /// Writes the chosen set to a temporary `.entitlements` file to share.
    static func export(keys: Set<String>, name: String = "ExtraTools.entitlements") throws -> URL {
        let data = try plistData(for: keys)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic])
        return url
    }
}
