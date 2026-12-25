//
//  OSVersion.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import Foundation
import UIKit

/// Runtime helpers for the iOS-version-aware pairing flows.
///
/// - iOS 27+: on-device self-pairing is possible, so Extra Tools can offer to
///   generate a pairing file on the phone itself.
/// - iOS 17.4–26.x: only importing a pairing file (RemoteRP / lockdown) works.
enum IOSVersion {
    /// True when the device runs iOS 27 or newer.
    static var isIOS27OrLater: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    /// True when the device runs iOS 26.4 or newer (RemoteRP keys accepted).
    static var isIOS26_4OrLater: Bool {
        if #available(iOS 26.4, *) { return true }
        return false
    }

    /// Host iOS version as "major.minor", used to choose the pairing record.
    static var marketingVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)"
    }

    /// Short label used in the UI.
    static var pairingFlowLabel: String {
        if isIOS27OrLater {
            return "iOS 27+ — on-device self-pairing available"
        }
        return "iOS 17.4–26.x — import a pairing file"
    }
}
