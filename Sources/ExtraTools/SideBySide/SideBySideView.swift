//
//  SideBySideView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Set up someone else's iPhone from this one: use your saved Apple ID (or
//  their temporary Apple ID), pair, choose an app, then sign and install it on
//  their iPhone and hand over the pairing file. The peer pairing and IPA stay
//  saved so the same-Wi-Fi refresh can update their app too.
//

import SwiftUI
import UniformTypeIdentifiers

struct SideBySideView: View {
    @ObservedObject private var model = SideBySideModel.shared
    @ObservedObject private var mine = AppleSession.mine
    @ObservedObject private var session = AppleSession.theirs
    @ObservedObject private var host = SideBySideModel.shared.host

    private enum ImportKind { case ipa, pairing }
    /// Not cleared on dismissal, so the result handler always sees it.
    @State private var importKind = ImportKind.ipa
    @State private var showsImporter = false
    @State private var address = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .sideBySide)
                accountChoiceCard
                if model.usesMyAccount {
                    AppleSignInCard(session: mine, title: "1. My Apple ID")
                } else {
                    AppleSignInCard(session: session, title: "1. Their Apple ID")
                }
                pairCard
                appCard
                installCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Side by Side")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.data, .item]) { result in
            guard case let .success(url) = result else { return }
            if importKind == .pairing {
                model.usePairingFile(url, address: address)
            } else {
                model.useIPA(url)
            }
        }
    }

    private var accountChoiceCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Use my saved Apple ID", isOn: $model.usesMyAccount)
                    .font(.subheadline.weight(.semibold))
                Text(model.usesMyAccount
                     ? "Uses the Apple ID saved in Extra Tools (Keychain token). The app on their iPhone is signed under your account, so you can refresh it later without asking them to sign in again."
                     : "Uses their Apple ID on your phone for this session only. Their password is never saved and their session is forgotten when you tap Done.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var pairCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("2. Pair their iPhone").font(ExtraToolsTheme.titleFont())
                Text("Both iPhones on the same Wi-Fi. On theirs (iOS 27), open Settings › Privacy & Security › Developer Mode and pick “Extra Tools (Side by Side)”.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let peer = model.peer {
                    ExtraToolsValueRow(title: peer.name, value: peer.host, valueColor: ExtraToolsTheme.success)
                }
                PairingHostStatus(host: host)

                ExtraToolsPrimaryButton(
                    title: "Start pairing",
                    systemImage: "iphone.radiowaves.left.and.right",
                    tint: .teal,
                    isEnabled: Bridge.isAvailable && !host.isWaiting && !model.isWorking
                ) {
                    Task { await model.pair() }
                }

                DisclosureGroup("iOS 17.4 to 26: use a pairing file") {
                    TextField("Their Wi-Fi IP address", text: $address)
                        .keyboardType(.numbersAndPunctuation)
                        .textFieldStyle(.roundedBorder)
                    Button("Choose remote pairing file") {
                        importKind = .pairing
                        showsImporter = true
                    }
                        .disabled(address.isEmpty || model.isWorking)
                }
                .font(.footnote)
            }
        }
    }

    private var appCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("3. Choose the app").font(ExtraToolsTheme.titleFont())
                ExtraToolsValueRow(title: "Selected", value: model.ipa == nil ? "None" : "Ready")

                ExtraToolsPrimaryButton(title: "Download LiveContainer + SideStore", systemImage: "arrow.down.circle", tint: .blue, isEnabled: !model.isWorking) {
                    Task { await model.downloadLatest() }
                }
                ExtraToolsPrimaryButton(title: "Pick an .ipa from Files", systemImage: "folder", tint: .indigo, isEnabled: !model.isWorking) {
                    importKind = .ipa
                    showsImporter = true
                }
                Toggle("Increased Memory Limit", isOn: $model.increasedMemory)
                    .font(.subheadline)
                Toggle("Refresh this app when I refresh mine (same Wi-Fi)", isOn: $model.refreshWithMine)
                    .font(.subheadline)
                Text("When both iPhones are on the same Wi-Fi, Extra Tools refreshes the app installed on their iPhone too when you refresh your apps. Their pairing and this .ipa are saved for later refreshes. If their iPhone is not reachable, you get a clear notice and your own refresh is not blocked.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.refreshWithMine && !model.usesMyAccount {
                    Text("Tip: turn on “Use my saved Apple ID” so the later refresh can sign their app with your saved Keychain token without asking them to sign in again.")
                        .font(.caption)
                        .foregroundStyle(ExtraToolsTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var installCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("4. Sign and install").font(ExtraToolsTheme.titleFont())
                if let peer = model.peer {
                    Text("Their iPhone: \(peer.name) (\(peer.host))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let stage = model.stage {
                    ProgressView(value: model.progress) { Text(stage).font(.footnote) }
                }
                ExtraToolsPrimaryButton(
                    title: "Install on their iPhone",
                    systemImage: "square.and.arrow.down.on.square",
                    tint: .green,
                    isEnabled: model.activeSession.hasActiveSession && model.peer != nil && model.ipa != nil && !model.isWorking
                ) {
                    Task { await model.install() }
                }
                if model.refreshWithMine {
                    ExtraToolsPrimaryButton(
                        title: model.installedBundleID == nil
                            ? "Refresh my apps + Side by Side app (install once first)"
                            : "Refresh my apps + Side by Side app",
                        systemImage: "arrow.triangle.2.circlepath",
                        tint: .teal,
                        isEnabled: model.installedBundleID != nil && model.peer != nil && model.ipa != nil && model.activeSession.hasActiveSession && !model.isWorking
                    ) {
                        Task { await model.refreshBoth() }
                    }
                }
                if let message = model.message {
                    Text(message)
                        .font(.footnote)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Done: remove their account and files", role: .destructive) {
                    Task { await model.reset() }
                }
                .font(.subheadline)
                .disabled(model.isWorking || host.isWaiting)
            }
        }
    }
}
