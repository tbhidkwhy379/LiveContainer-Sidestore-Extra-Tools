//
//  PairingModels.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import Foundation

/// The two pairing file flavours SideStore accepts. The names match the files
/// SideStore writes in its own Documents folder, so a file Extra Tools installs
/// is the file SideStore reads.
enum PairingFileKind: String, CaseIterable, Identifiable {
    case remoteRP
    case lockdown

    var id: String { rawValue }

    var fileName: String {
        switch self {
        case .remoteRP: return "PairingFile_RemoteRP.plist"
        case .lockdown: return "PairingFile_Lockdown.plist"
        }
    }

    var displayName: String {
        switch self {
        case .remoteRP: return "Remote pairing (RSD)"
        case .lockdown: return "Lockdown pairing"
        }
    }
}

/// One app that can be given the saved pairing file.
struct PairingAppTarget: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    /// Target key used by the bridge ("SideStore", "StikDebug", ...).
    let target: String
    let bundleID: String?
    let isLocal: Bool
}

struct PairingFileInfo: Identifiable, Equatable {
    let kind: PairingFileKind
    let url: URL
    let modified: Date
    let bytes: Int
    let deviceUDID: String?

    var id: String { kind.rawValue }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    var modifiedText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: modified)
    }
}

enum PairingFileError: LocalizedError {
    case unreadable
    case notAPairingFile
    case writeFailed(String)
    case confirmationRequired

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "The file could not be read. Copy it to the device and try again."
        case .notAPairingFile:
            return "This file is not a pairing file. Choose a .plist, .mobiledevicepairing or .mobiledevicepair file."
        case .writeFailed(let detail):
            return "The pairing file could not be saved. \(detail)"
        case .confirmationRequired:
            return "The saved pairing file is kept. Tap Reset / Unpair and confirm to remove it."
        }
    }
}

/// Reads the property list and reports what the file looks like. This is a
/// strict check: an unknown file is rejected instead of being copied over a
/// working pairing file.
enum PairingFileParser {
    struct Inspection {
        let kind: PairingFileKind
        let deviceUDID: String?
    }

    static func inspect(_ data: Data) -> Inspection? {
        guard !data.isEmpty else { return nil }

        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
              let dictionary = plist as? [String: Any]
        else {
            return nil
        }

        let keys = Set(dictionary.keys)

        // Certificate records: with a root key or certificate it is lockdown.
        // A remote pairing (RPPairing) record has no certificates at all; these
        // three keys are what SideStore's minimuxer requires for it.
        let kind: PairingFileKind
        if keys.isSuperset(of: ["DeviceCertificate", "HostCertificate"]) {
            kind = keys.contains("RootPrivateKey") || keys.contains("RootCertificate")
                ? .lockdown
                : .remoteRP
        } else if keys.isSuperset(of: ["private_key", "public_key", "identifier"]) {
            kind = .remoteRP
        } else {
            return nil
        }

        let udidKeys = ["DeviceIdentifier", "DeviceUDID", "UDID", "UniqueDeviceID"]
        let udid = udidKeys.compactMap { dictionary[$0] as? String }.first

        return Inspection(kind: kind, deviceUDID: udid)
    }
}
