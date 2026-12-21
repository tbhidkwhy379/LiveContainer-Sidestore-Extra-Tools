//
//  EntitlementsView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct EntitlementsView: View {
    @State private var showsImporter = false
    @State private var report: EntitlementReport?
    @State private var errorMessage: String?
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .entitlements)

                if let report {
                    summaryCard(report)
                    rowsCard(report)
                } else {
                    emptyCard
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Entitlements")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: [.propertyList, .xml, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    report = try EntitlementsInspector.inspect(fileAt: url)
                    errorMessage = nil
                } catch {
                    errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .alert(
            "Entitlements",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var emptyCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Inspect an app's rights")
                    .font(ExtraToolsTheme.titleFont())
                Text("""
                Choose a provisioning profile, an .entitlements file or an \
                entitlements plist. Extra Tools reads the file on the device and \
                never uploads it.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                ExtraToolsPrimaryButton(title: "Choose a file", systemImage: "doc.badge.magnifyingglass", tint: .purple) {
                    showsImporter = true
                }
            }
        }
    }

    private func summaryCard(_ report: EntitlementReport) -> some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(report.sourceName)
                        .font(ExtraToolsTheme.titleFont())
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ExtraToolsStatusPill(
                        text: "\(report.rows.count) keys",
                        systemImage: "key",
                        tint: .purple
                    )
                }

                Divider()

                if let team = report.teamIdentifier {
                    ExtraToolsValueRow(title: "Team", value: team)
                }
                if let expiry = report.expiry {
                    ExtraToolsValueRow(title: "Expires", value: expiry)
                }

                HStack(spacing: 12) {
                    Button {
                        showsImporter = true
                    } label: {
                        Label("Choose another file", systemImage: "doc.badge.plus")
                    }
                    .font(.subheadline)

                    Spacer(minLength: 0)

                    Button {
                        UIPasteboard.general.string = report.rawText
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.purple)
            }
        }
    }

    private func rowsCard(_ report: EntitlementReport) -> some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Keys")
                    .font(ExtraToolsTheme.titleFont())

                ForEach(report.rows) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.key)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(row.value)
                            .font(.footnote)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if row.id != report.rows.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}
