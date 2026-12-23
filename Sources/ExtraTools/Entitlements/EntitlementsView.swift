//
//  EntitlementsView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Pick the standalone apps installed directly on this iPhone, turn on the
//  capabilities they should ask for, and save one `.entitlements` file per
//  app. Apps inside LiveContainer are never listed and get no custom
//  entitlements. The UI marks which keys work with a free Apple ID and which
//  need a paid developer team. Exporting a file does not sign anything.
//  Increased Memory Limit is turned on for real by DeviceAppsCard.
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

    @State private var standaloneApps: [StandaloneApp] = []
    @State private var targetApps: Set<String> = []
    @State private var savedText: String?
    @State private var appsStatus: String?
    @State private var isLoadingApps = false

    private var chosenApps: [StandaloneApp] {
        standaloneApps.filter { targetApps.contains($0.bundleID) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .entitlements)

                DeviceAppsCard()
                appsCard
                if let report {
                    importedCard(report)
                }
                capabilitiesCard

                if !unknownKeys.isEmpty {
                    otherKeysCard
                }

                freeVsPaidCard
                exportCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Entitlements")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Task { await reloadApps() } }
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

    // MARK: - Apps

    private var appsCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Standalone apps on this iPhone")
                        .font(ExtraToolsTheme.titleFont())
                    Spacer(minLength: 8)
                    ExtraToolsStatusPill(
                        text: "\(targetApps.count) selected",
                        systemImage: "checklist",
                        tint: .purple
                    )
                }

                if standaloneApps.isEmpty {
                    Text("No standalone sideloaded app found. Apps inside LiveContainer are not listed: they do not get custom entitlements. Install an app directly on the phone with Side by Side or SideStore, then tap Refresh.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(standaloneApps) { app in
                        appRow(app)
                        if app.id != standaloneApps.last?.id { Divider() }
                    }
                }

                if let appsStatus {
                    Text(appsStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 12) {
                    Button(isLoadingApps ? "Refreshing…" : "Refresh") {
                        Task { await reloadApps() }
                    }
                    .font(.subheadline)
                    .disabled(isLoadingApps)
                    Spacer(minLength: 0)
                    Button(targetApps.count == standaloneApps.count && !standaloneApps.isEmpty ? "Clear selection" : "Select all") {
                        if targetApps.count == standaloneApps.count && !standaloneApps.isEmpty {
                            targetApps.removeAll()
                        } else {
                            targetApps = Set(standaloneApps.map(\.bundleID))
                        }
                    }
                    .font(.subheadline)
                    .disabled(standaloneApps.isEmpty)
                }
                .foregroundStyle(.purple)
                .buttonStyle(.plain)
            }
        }
    }

    private func appRow(_ app: StandaloneApp) -> some View {
        Button {
            if targetApps.contains(app.bundleID) {
                targetApps.remove(app.bundleID)
            } else {
                targetApps.insert(app.bundleID)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: targetApps.contains(app.bundleID) ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20))
                    .foregroundStyle(targetApps.contains(app.bundleID) ? .purple : .secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(app.bundleID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(app.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Capabilities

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

    private var freeVsPaidCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Free Apple ID vs paid developer account", systemImage: "person.crop.circle.badge.questionmark")
                    .font(.subheadline.weight(.semibold))

                Text("""
                Free Apple ID: Game Center, HealthKit, HomeKit, multipath networking, Wi-Fi info \
                and Increased Memory Limit. Turn the memory limit on above, then refresh the app.

                Paid developer account: the debugging memory limit and extended virtual addressing \
                need a paid team and a profile that includes them.

                A .entitlements file only records what you want. It does not sign an app, and a \
                signer drops any key the profile does not allow.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var exportCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Save for the selected apps")
                    .font(ExtraToolsTheme.titleFont())

                Text(exportSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ExtraToolsPrimaryButton(
                    title: "Save .entitlements for selected apps",
                    systemImage: "square.and.arrow.down.on.square",
                    tint: .purple,
                    isEnabled: !selected.isEmpty && !targetApps.isEmpty
                ) {
                    saveForApps()
                }

                ExtraToolsPrimaryButton(
                    title: "Share one .entitlements file",
                    systemImage: "square.and.arrow.up",
                    tint: .indigo,
                    isEnabled: !selected.isEmpty
                ) {
                    export()
                }

                if let savedText {
                    Text(savedText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("A standalone app keeps its old rights until it is signed again with this file. Extra Tools writes the file and does not sign apps. Apps inside LiveContainer are not changed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var exportSummary: String {
        if selected.isEmpty {
            return "Turn on at least one capability."
        }
        if targetApps.isEmpty {
            return "Select at least one standalone app above."
        }
        let paid = selected.filter { EntitlementCatalog.capability(forKey: $0)?.needsPaidTeam == true }.count
        let free = selected.count - paid
        return "\(selected.count) key\(selected.count == 1 ? "" : "s") for \(targetApps.count) app\(targetApps.count == 1 ? "" : "s"): \(free) work on a free Apple ID, \(paid) need a paid developer team."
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
                    Text(capability.needsPaidTeam ? "paid team" : "free Apple ID")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (capability.needsPaidTeam ? Color.orange : Color.green).opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(capability.needsPaidTeam ? .orange : .green)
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

    @MainActor
    private func reloadApps() async {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }
        do {
            let apps = try await StandaloneAppsCatalog.load()
            standaloneApps = apps
            let known = Set(apps.map(\.bundleID))
            targetApps = targetApps.intersection(known)
            appsStatus = apps.isEmpty ? "No standalone sideloaded app found on this iPhone." : nil
        } catch {
            standaloneApps = []
            targetApps = []
            appsStatus = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) {
        do {
            let inspected = try EntitlementsInspector.inspect(fileAt: url)
            report = inspected
            errorMessage = nil

            let keys = Set(inspected.rows.map(\.key))
            let known = Set(EntitlementCatalog.all.map(\.key))
            // A profile often carries `get-task-allow = false`; keep it off.
            selected = Set(inspected.rows.filter(\.isEnabled).map(\.key)).intersection(known)
            unknownKeys = keys.subtracting(known).sorted()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveForApps() {
        do {
            let urls = try EntitlementsStore.save(keys: selected, for: chosenApps)
            savedText = "Saved \(urls.count) file\(urls.count == 1 ? "" : "s") in Documents/ExtraTools/Entitlements."
            errorMessage = nil
            if let first = urls.first {
                exported = ExtraToolsExportedProfile(url: first)
            }
        } catch {
            errorMessage = error.localizedDescription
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
