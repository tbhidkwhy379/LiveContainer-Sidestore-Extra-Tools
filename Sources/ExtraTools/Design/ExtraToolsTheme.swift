//
//  ExtraToolsTheme.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Native iOS look: system backgrounds, material cards, SF Symbols and
//  semantic colours, so light and dark mode are handled without a second
//  colour set. No artwork or layout is taken from another project.
//

import SwiftUI
import UIKit

enum ExtraToolsTheme {
    /// Page background. Follows the system grouped background in both modes.
    static let page = LinearGradient(
        colors: [Color(uiColor: .systemGroupedBackground),
                 Color(uiColor: .systemGroupedBackground).opacity(0.92)],
        startPoint: .top,
        endPoint: .bottom
    )

    static let innerStroke = LinearGradient(
        colors: [Color.primary.opacity(0.16), Color.primary.opacity(0.03)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let success = Color.green
    static let warning = Color.orange
    static let danger = Color.red

    static func titleFont() -> Font { .title3.weight(.semibold) }
    static func captionFont() -> Font { .footnote }
}

/// A rounded card with a soft stroke. Used by every Extra Tools page so the
/// spacing and corner radius stay the same across the app.
struct ExtraToolsCard<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(ExtraToolsTheme.innerStroke, lineWidth: 1)
                    }
            }
    }
}

/// A small status pill, for example "Paired" or "Not paired".
struct ExtraToolsStatusPill: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint)
    }
}

/// A page main action. One style for every tool, so nothing looks out of place.
struct ExtraToolsPrimaryButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .accentColor
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(tint.opacity(isEnabled ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(isEnabled ? tint : Color.secondary)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// A row that explains a value: title on the left, value on the right.
struct ExtraToolsValueRow: View {
    let title: String
    let value: String
    var valueColor: Color = .secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            Text(value)
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

/// Shared header used at the top of each tool page.
struct ExtraToolsToolHeader: View {
    let tool: ExtraTool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: tool.symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(tool.tint.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.title)
                    .font(.title3.weight(.semibold))
                Text(tool.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}
