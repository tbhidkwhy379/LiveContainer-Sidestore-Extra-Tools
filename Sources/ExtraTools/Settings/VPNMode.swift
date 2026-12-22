//
//  VPNMode.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  The user picks how this device reaches SideStore's loopback server:
//  WireGuard with the bundled Loopback.conf, or a LocalDevVPN app they already
//  installed. The choice drives the text on Side by Side, Pairing and Location.
//  LocalDevVPN is never bundled in this .ipa.
//

import SwiftUI

enum VPNMode: String, CaseIterable, Identifiable {
    case wireGuard
    case localDevVPN

    static let storageKey = "ExtraToolsVPNMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wireGuard: return "WireGuard"
        case .localDevVPN: return "LocalDevVPN"
        }
    }

    var subtitle: String {
        switch self {
        case .wireGuard: return "Bundled Loopback.conf"
        case .localDevVPN: return "Installed app"
        }
    }

    var symbol: String {
        switch self {
        case .wireGuard: return "shield.lefthalf.filled"
        case .localDevVPN: return "network.badge.shield.half.filled"
        }
    }

    var tint: Color {
        switch self {
        case .wireGuard: return .teal
        case .localDevVPN: return .indigo
        }
    }

    /// Both tunnels answer on the same loopback port, so one check works for
    /// both modes.
    var loopbackPort: UInt16 { 51820 }

    var setupSteps: [String] {
        switch self {
        case .wireGuard:
            return [
                "Install WireGuard from the App Store. Do not sideload it.",
                "In Extra Tools › Settings, tap Export Loopback.conf to WireGuard.",
                "Open the profile in WireGuard and turn the tunnel on.",
                "In the built-in SideStore, turn on EMProxy (WireGuard) Server.",
            ]
        case .localDevVPN:
            return [
                "Open the LocalDevVPN app you already installed.",
                "Turn its tunnel on and keep it on.",
                "Return here and tap Check tunnel.",
                "Extra Tools does not bundle LocalDevVPN; it only uses the tunnel you installed.",
            ]
        }
    }

    var pairingHint: String {
        switch self {
        case .wireGuard:
            return "SideStore needs the WireGuard tunnel and EMProxy on for pairing and refresh."
        case .localDevVPN:
            return "SideStore uses the tunnel from your LocalDevVPN app for pairing and refresh."
        }
    }

    static var current: VPNMode {
        VPNMode(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .wireGuard
    }
}

/// Segmented picker shared by first-time setup, Settings and the tool pages.
struct VPNModePicker: View {
    @AppStorage(VPNMode.storageKey) private var stored = VPNMode.wireGuard.rawValue

    var body: some View {
        Picker("Tunnel", selection: $stored) {
            ForEach(VPNMode.allCases) { mode in
                Text(mode.title).tag(mode.rawValue)
            }
        }
        .pickerStyle(.segmented)
    }
}

/// The steps for the selected tunnel, with the picker above them.
struct VPNModeCard: View {
    var showsTitle = true
    @AppStorage(VPNMode.storageKey) private var stored = VPNMode.wireGuard.rawValue

    private var mode: VPNMode { VPNMode(rawValue: stored) ?? .wireGuard }

    var body: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                if showsTitle {
                    HStack(spacing: 8) {
                        Image(systemName: mode.symbol)
                            .foregroundStyle(mode.tint)
                        Text("Loopback tunnel")
                            .font(ExtraToolsTheme.titleFont())
                    }
                }

                VPNModePicker()

                Text(mode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(Array(mode.setupSteps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1).")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(mode.tint)
                        Text(step)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
