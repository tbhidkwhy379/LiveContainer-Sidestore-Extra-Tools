//
//  SideBySideView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Set up someone else's iPhone from this one: their Apple ID, pair, choose an
//  app, then sign and install it on their iPhone and hand over the pairing file.
//

import SwiftUI
import UniformTypeIdentifiers

struct SideBySideView: View {
    @ObservedObject private var model = SideBySideModel.shared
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
                AppleSignInCard(session: session, title: "1. Their Apple ID")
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
            }
        }
    }

    private var installCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("4. Sign and install").font(ExtraToolsTheme.titleFont())

                if let stage = model.stage {
                    ProgressView(value: model.progress) { Text(stage).font(.footnote) }
                }
                ExtraToolsPrimaryButton(
                    title: "Install on their iPhone",
                    systemImage: "square.and.arrow.down.on.square",
                    tint: .green,
                    isEnabled: session.email != nil && model.peer != nil && model.ipa != nil && !model.isWorking
                ) {
                    Task { await model.install() }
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
