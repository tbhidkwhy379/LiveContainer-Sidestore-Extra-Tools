//
//  EntitlementsView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Toggle the extra capabilities a sideloaded app should ask for, then share
//  the `.entitlements` file for signing. An imported profile or plist fills the
//  toggles, so the user can see what an app already has.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct EntitlementsView: View {
    @State private var showsImporter = false
    @State private var selected: Set<String> = []
    @State private var report: EntitlementReport?
    @State private var errorMessage: String?
    @State private var exported: ExtraToolsExportedProfile?
    @State private var unknownKeys: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .entitlements)

                if let report {
                    importedCard(report)
                }
                capabilitiesCard

                if !unknownKeys.isEmpty {
                    otherKeysCard
                }

                exportCard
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
                importFile(url)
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
        .sheet(item: $exported) { item in
            ExtraToolsShareSheet(items: [item.url])
        }
    }

    // MARK: - Cards

    private var capabilitiesCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Capabilities")
                        .font(ExtraToolsTheme.titleFont())
                    Spacer(minLength: 8)
                    ExtraToolsStatusPill(text: "\(selected.count) on", systemImage: "switch.2", tint: .purple)
                }

                ForEach(EntitlementCatalog.groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(EntitlementCatalog.all.filter { $0.group == group }) { capability in
                            capabilityRow(capability)
                        }
                    }
                }

                HStack(spacing: 12) {
                    Button("Clear all") { selected.removeAll() }
                        .font(.subheadline)
                    Spacer(minLength: 0)
                    Button("Choose file") { showsImporter = true }
                        .font(.subheadline)
                }
                .foregroundStyle(.purple)
                .buttonStyle(.plain)
            }
        }
    }

    private func importedCard(_ report: EntitlementReport) -> some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(report.sourceName)
                        .font(ExtraToolsTheme.titleFont())
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ExtraToolsStatusPill(text: "\(report.rows.count) keys", systemImage: "key", tint: .purple)
                }
                if let team = report.teamIdentifier {
                    ExtraToolsValueRow(title: "Team", value: team)
                }
                if let expiry = report.expiry {
                    ExtraToolsValueRow(title: "Expires", value: expiry)
                }
                Text("The toggles below show the keys this file already has.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var otherKeysCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Other keys in the imported file")
                    .font(ExtraToolsTheme.titleFont())
                ForEach(unknownKeys, id: \.self) { key in
                    Text(key)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var exportCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Export")
                    .font(ExtraToolsTheme.titleFont())

                Text(selected.isEmpty
                     ? "Turn on at least one capability to export a file."
                     : "The file contains \(selected.count) key\(selected.count == 1 ? "" : "s"). Apply it when the app is signed again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ExtraToolsPrimaryButton(
                    title: "Share .entitlements",
                    systemImage: "square.and.arrow.up",
                    tint: .purple,
                    isEnabled: !selected.isEmpty
                ) {
                    export()
                }

                Text("A sideloaded app keeps its old rights until it is signed again with this file. Extra Tools writes the file and does not sign apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Rows

    private func capabilityRow(_ capability: EntitlementCapability) -> some View {
        Toggle(isOn: Binding(
            get: { selected.contains(capability.key) },
            set: { isOn in
                if isOn {
                    selected.insert(capability.key)
                } else {
                    selected.remove(capability.key)
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(capability.title)
                        .font(.subheadline.weight(.medium))
                    if capability.needsPaidTeam {
                        Text("paid team")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text(capability.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(capability.key)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary.opacity(0.8))
            }
        }
        .tint(.purple)
    }

    // MARK: - Actions

    private func importFile(_ url: URL) {
        do {
            let inspected = try EntitlementsInspector.inspect(fileAt: url)
            report = inspected
            errorMessage = nil

            let keys = Set(inspected.rows.map(\.key))
            let known = Set(EntitlementCatalog.all.map(\.key))
            selected = keys.intersection(known)
            unknownKeys = keys.subtracting(known).sorted()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func export() {
        do {
            let url = try EntitlementCatalog.export(keys: selected)
            exported = ExtraToolsExportedProfile(url: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
