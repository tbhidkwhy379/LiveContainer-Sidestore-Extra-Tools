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
//  Every entitlement can be selected and attempted, like siboot. Apple's
//  provisioning server decides what the signed-in account supports; Extra
//  Tools reports only the keys Apple refuses.
//  App Groups are written with the team ID: group.<bundleID>.<teamID>.
//

import Foundation

enum EntitlementValueKind: Hashable {
    case boolean
    case appGroups
    case personalVPN
}

struct EntitlementCapability: Identifiable, Hashable {
    let key: String
    let title: String
    let detail: String
    let group: String
    let needsPaidTeam: Bool
    let valueKind: EntitlementValueKind

    var id: String { key }

    var availabilityLabel: String {
        needsPaidTeam ? "attempted" : "free Apple ID"
    }
}

struct EntitlementPlist {
    let data: Data
    let applied: [String]
    let stripped: [String]
}

enum EntitlementCatalog {
    static let all: [EntitlementCapability] = [
        EntitlementCapability(
            key: "com.apple.security.application-groups",
            title: "App Groups",
            detail: "Shares a container with extensions or companion apps. On a free Apple ID the group is mapped to group.<bundleID>.<teamID> and registered on the App ID.",
            group: "Sharing",
            needsPaidTeam: false,
            valueKind: .appGroups
        ),
        EntitlementCapability(
            key: "com.apple.developer.kernel.increased-memory-limit",
            title: "Increased Memory Limit",
            detail: "Gives the app a higher memory limit than the default for its device class. Works with a free Apple ID: enable it on the App ID, then refresh or sign the app again.",
            group: "Memory",
            needsPaidTeam: false,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.kernel.increased-debugging-memory-limit",
            title: "Increased Debugging Memory Limit",
            detail: "Raises the memory limit while a debugger is attached. In SideSign's free entitlement set; if Apple refuses the App ID capability on a free account, Extra Tools reports it clearly instead of failing the signature.",
            group: "Memory",
            needsPaidTeam: false,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.kernel.extended-virtual-addressing",
            title: "Extended Virtual Addressing",
            detail: "Lets the app use a wider virtual address space on 64-bit devices. In SideSign's free entitlement set; if Apple refuses the App ID capability on a free account, Extra Tools reports it clearly.",
            group: "Memory",
            needsPaidTeam: false,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "inter-app-audio",
            title: "Inter-App Audio",
            detail: "Lets the app publish or connect to Inter-App Audio nodes. Supported on a free Apple ID and enabled as an App ID feature.",
            group: "Media",
            needsPaidTeam: false,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.game-center",
            title: "Game Center",
            detail: "Turns on Game Center, leaderboards and achievements. Not supported by Apple on a free Apple ID account.",
            group: "Apple services",
            needsPaidTeam: true,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.healthkit",
            title: "HealthKit",
            detail: "Access to read and write health data. Not supported by Apple on a free Apple ID account.",
            group: "Apple services",
            needsPaidTeam: true,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.homekit",
            title: "HomeKit",
            detail: "Access to HomeKit accessories and scenes. Not supported by Apple on a free Apple ID account.",
            group: "Apple services",
            needsPaidTeam: true,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.multipath",
            title: "Multipath Networking",
            detail: "Uses Wi-Fi and cellular together when the app sends data. Not supported by Apple on a free Apple ID account.",
            group: "Network",
            needsPaidTeam: true,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.wifi-info",
            title: "Wi-Fi Info",
            detail: "Reads the name of the current Wi-Fi network. Not supported by Apple on a free Apple ID account.",
            group: "Network",
            needsPaidTeam: true,
            valueKind: .boolean
        ),
        EntitlementCapability(
            key: "com.apple.developer.networking.vpn.api",
            title: "Personal VPN",
            detail: "Allows the app to create and manage a Personal VPN configuration. If Apple does not permit it on a free account, Extra Tools skips or warns instead of failing signing.",
            group: "Network",
            needsPaidTeam: false,
            valueKind: .personalVPN
        ),
        EntitlementCapability(
            key: "get-task-allow",
            title: "Debugging",
            detail: "Allows a debugger to attach to the app. Included in the development provisioning profile when the app is signed.",
            group: "Developer",
            needsPaidTeam: false,
            valueKind: .boolean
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

    /// App Group value with the team ID suffix, so free and paid teams map to
    /// the same group Apple grants in the provisioning profile.
    static func appGroupIdentifier(bundleID: String, teamID: String?) -> String {
        if let teamID, !teamID.isEmpty {
            return "group.\(bundleID).\(teamID)"
        }
        return "group.\(bundleID)"
    }

    /// Builds an `.entitlements` property list from the chosen keys. Every
    /// chosen key is attempted; Apple's provisioning server decides whether the
    /// signed-in account supports it. Nothing is stripped up front.
    static func plistData(
        for keys: Set<String>,
        bundleID: String = "",
        teamID: String? = nil,
        freeTeam: Bool = false
    ) throws -> EntitlementPlist {
        var dictionary: [String: Any] = [:]
        var applied: [String] = []
        let stripped: [String] = []
        _ = freeTeam

        for key in keys.sorted() {
            guard let capability = capability(forKey: key) else { continue }
            switch capability.valueKind {
            case .appGroups:
                let target = bundleID.isEmpty ? "com.example.app" : bundleID
                dictionary[key] = [appGroupIdentifier(bundleID: target, teamID: teamID)]
            case .boolean:
                dictionary[key] = true
            case .personalVPN:
                dictionary[key] = ["allow-vpn"]
            }
            applied.append(key)
        }

        let data = try PropertyListSerialization.data(
            fromPropertyList: dictionary,
            format: .xml,
            options: 0
        )
        return EntitlementPlist(data: data, applied: applied, stripped: stripped)
    }

    /// Writes the chosen set to a temporary `.entitlements` file to share.
    static func export(
        keys: Set<String>,
        bundleID: String = "",
        teamID: String? = nil,
        freeTeam: Bool = false,
        name: String = "ExtraTools.entitlements"
    ) throws -> URL {
        let built = try plistData(for: keys, bundleID: bundleID, teamID: teamID, freeTeam: freeTeam)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try built.data.write(to: url, options: [.atomic])
        return url
    }
}
