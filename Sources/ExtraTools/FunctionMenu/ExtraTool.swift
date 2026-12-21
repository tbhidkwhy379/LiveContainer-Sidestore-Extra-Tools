//
//  ExtraTool.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI

/// The five functions of Extra Tools. Nothing else is shown in the menu.
enum ExtraTool: String, CaseIterable, Identifiable, Hashable {
    case sideBySide
    case pairing
    case jit
    case entitlements
    case location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sideBySide: return "Side by Side"
        case .pairing: return "Pairing"
        case .jit: return "JIT"
        case .entitlements: return "Entitlements"
        case .location: return "Location"
        }
    }

    var subtitle: String {
        switch self {
        case .sideBySide: return "Two devices over one tunnel"
        case .pairing: return "Shared with SideStore"
        case .jit: return "Attach JIT to a running app"
        case .entitlements: return "Inspect an app's rights"
        case .location: return "Simulate a GPS position"
        }
    }

    var symbol: String {
        switch self {
        case .sideBySide: return "rectangle.connected.to.line.below"
        case .pairing: return "link.badge.plus"
        case .jit: return "bolt.horizontal.circle"
        case .entitlements: return "checkmark.seal"
        case .location: return "location.circle"
        }
    }

    var tint: Color {
        switch self {
        case .sideBySide: return .teal
        case .pairing: return .blue
        case .jit: return .orange
        case .entitlements: return .purple
        case .location: return .green
        }
    }
}

/// One card in the Function Menu grid.
struct ExtraToolCard: View {
    let tool: ExtraTool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: tool.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(tool.tint.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(tool.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(tool.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(ExtraToolsTheme.innerStroke, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tool.title). \(tool.subtitle)")
    }
}
