//
//  ExtraToolsRootView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI

/// The main screen of the embedded module. It is a tab in the LiveContainer
/// host, so the host still ships as one `.app` and one `.ipa`.
struct ExtraToolsRootView: View {
    @StateObject private var pairing = PairingController()
    @State private var showsSettings = false

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusStrip

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(ExtraTool.allCases) { tool in
                            NavigationLink(value: tool) {
                                ExtraToolCard(tool: tool)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(ExtraToolsTheme.page.ignoresSafeArea())
            .navigationTitle("Function Menu")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Extra Tools settings")
                }
            }
            .navigationDestination(for: ExtraTool.self) { tool in
                destination(for: tool)
            }
            .sheet(isPresented: $showsSettings) {
                ExtraToolsSettingsView(pairing: pairing)
            }
            .task {
                pairing.refresh()
                await AppleSession.mine.restoreIfNeeded()
            }
        }
        .modifier(BridgePromptPresenter())
    }

    private var statusStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: pairing.isReadyForSideStore ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(pairing.isReadyForSideStore ? ExtraToolsTheme.success : ExtraToolsTheme.warning)

            VStack(alignment: .leading, spacing: 2) {
                Text(pairing.isReadyForSideStore ? "Paired" : "Not paired")
                    .font(.subheadline.weight(.semibold))
                Text(pairing.isReadyForSideStore
                     ? "SideStore and Extra Tools use the same pairing file."
                     : "Open Pairing to add the file SideStore needs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemGroupedBackground))
        }
    }

    @ViewBuilder
    private func destination(for tool: ExtraTool) -> some View {
        switch tool {
        case .sideBySide:
            SideBySideView()
        case .pairing:
            PairingView(controller: pairing)
        case .signing:
            SigningView()
        case .entitlements:
            EntitlementsView()
        case .location:
            LocationView()
        }
    }
}

/// Shows the bridge's questions above whichever tool page is open.
private struct BridgePromptPresenter: ViewModifier {
    @ObservedObject private var prompter = BridgePrompter.shared

    func body(content: Content) -> some View {
        content.sheet(item: $prompter.prompt) { prompt in
            BridgePromptSheet(prompt: prompt)
        }
    }
}
