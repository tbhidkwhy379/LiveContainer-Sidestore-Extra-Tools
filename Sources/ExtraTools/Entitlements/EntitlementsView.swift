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
    @State private var applyText: String?
    @State private var appsStatus: String?
    @State private var isLoadingApps = false
    @State private var isApplying = false
    @ObservedObject private var account = AppleSession.mine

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
                    Text("Apps on this iPhone")
                        .font(ExtraToolsTheme.titleFont())
                    Spacer(minLength: 8)
                    ExtraToolsStatusPill(
                        text: "\(targetApps.count) selected",
                        systemImage: "checklist",
                        tint: .purple
                    )
                }

                if standaloneApps.isEmpty {
                    Text("No standalone sideloaded app found yet. LiveContainer itself (com.kdt.livecontainer) is included alongside apps installed directly on this iPhone. Apps that run inside LiveContainer are not listed. Install an app directly on the phone with Side by Side or SideStore, then tap Refresh.")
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

                if account.isFreeTeam {
                    Text("Signed in with a free Apple ID. Paid-only capabilities are disabled here and stripped from saves and applies; Apple never receives them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !account.hasActiveSession && !account.isRestoring {
                    Text("Sign in to Your Apple ID to mark paid-only capabilities as unavailable for a free account.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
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
                Free Apple ID: App Groups (mapped to group.<bundleID>.<teamID>), Inter-App Audio, \
                get-task-allow, Increased Memory Limit, Increased Debugging Memory Limit and Extended \
                Virtual Addressing. Increased Memory Limit is enabled on the App ID and works on free \
                accounts; turn it on above, then refresh the app.

                Paid developer team only: Game Center, HealthKit, HomeKit, Multipath Networking and \
                Wi-Fi Info. On a free account these keys are disabled/stripped and reported clearly \
                instead of causing an opaque signing failure.

                A .entitlements file records what you want. SideStore refresh applies it when the app \
                is in its Apps folder; Apply to selected App IDs changes the App ID capabilities now.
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
                    title: isApplying ? "Applying…" : "Apply to selected App IDs",
                    systemImage: "checkmark.seal",
                    tint: .green,
                    isEnabled: account.hasActiveSession && !selected.isEmpty && !targetApps.isEmpty && !isApplying
                ) {
                    Task { await applyEntitlements() }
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
                if let applyText {
                    Text(applyText)
                        .font(.caption)
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("A standalone app keeps its old rights until it is signed again with this file. When SideStore has the app in its Apps folder, Extra Tools also writes the custom entitlements file SideStore reads at the next refresh. Apply to selected App IDs turns on App Groups, Increased Memory Limit, Inter-App Audio and the other App ID capabilities Apple allows; paid-only keys are stripped with a clear result on a free Apple ID. Apps inside LiveContainer are not changed.")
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
        var summary = "\(selected.count) key\(selected.count == 1 ? "" : "s") for \(targetApps.count) app\(targetApps.count == 1 ? "" : "s"): \(free) work on a free Apple ID, \(paid) need a paid developer team."
        if account.isFreeTeam && paid > 0 {
            summary += " You are signed in with a free Apple ID, so \(paid) paid-only key\(paid == 1 ? "" : "s") will be stripped."
        } else if !account.hasActiveSession && !account.isRestoring {
            summary += " Sign in to see which keys your account supports."
        }
        return summary
    }

    // MARK: - Rows

    private func capabilityRow(_ capability: EntitlementCapability) -> some View {
        let unsupportedOnFree = account.isFreeTeam && capability.needsPaidTeam
        return Toggle(isOn: Binding(
            get: { selected.contains(capability.key) },
            set: { isOn in
                guard !unsupportedOnFree else { return }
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
                    Text(capability.availabilityLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (capability.needsPaidTeam ? Color.orange : Color.green).opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(capability.needsPaidTeam ? .orange : .green)
                    if unsupportedOnFree {
                        Text("unsupported on free Apple ID")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.14), in: Capsule())
                            .foregroundStyle(.red)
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
        .disabled(unsupportedOnFree)
        .opacity(unsupportedOnFree ? 0.65 : 1)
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
            let outcome = try EntitlementsStore.save(
                keys: selected,
                for: chosenApps,
                teamID: account.teamID,
                freeTeam: account.isFreeTeam
            )
            var lines = ["Saved \(outcome.urls.count) file\(outcome.urls.count == 1 ? "" : "s") in Documents/ExtraTools/Entitlements."]
            if !outcome.sideStoreURLs.isEmpty {
                lines.append("Synced \(outcome.sideStoreURLs.count) custom entitlement file\(outcome.sideStoreURLs.count == 1 ? "" : "s") into SideStore's Apps folder for the next refresh.")
            } else {
                lines.append("SideStore's Apps folder has no matching app entry yet; the .entitlements file is saved in Extra Tools.")
            }
            if !outcome.stripped.isEmpty {
                lines.append("Stripped for a free Apple ID: \(outcome.stripped.joined(separator: ", ")).")
            }
            if let teamID = outcome.usedTeamID, selected.contains("com.apple.security.application-groups") {
                lines.append("App Groups use the team ID \(teamID).")
            }
            savedText = lines.joined(separator: "\n")
            errorMessage = nil
            if let first = outcome.urls.first {
                exported = ExtraToolsExportedProfile(url: first)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func applyEntitlements() async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        applyText = nil
        do {
            let result = try await Bridge.run([
                "op": "apply_entitlements",
                "slot": account.slot,
                "bundle_ids": Array(targetApps).sorted(),
                "keys": Array(selected).sorted(),
            ])
            let entries = result as? [[String: Any]] ?? []
            let lines = entries.map { entry -> String in
                let app = entry["bundle_id"] as? String ?? ""
                let key = entry["key"] as? String ?? ""
                let status = entry["status"] as? String ?? ""
                let detail = entry["detail"] as? String ?? ""
                return "\(app) [\(key)] \(status): \(detail)"
            }
            applyText = (lines + ["Now refresh or sign the selected apps again so their profiles pick up the changes."])
                .joined(separator: "\n")
        } catch {
            applyText = error.localizedDescription
        }
    }

    private func export() {
        do {
            let url = try EntitlementCatalog.export(
                keys: selected,
                teamID: account.teamID,
                freeTeam: account.isFreeTeam
            )
            exported = ExtraToolsExportedProfile(url: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
