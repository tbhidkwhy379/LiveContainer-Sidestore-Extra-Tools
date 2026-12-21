//
//  SideBySideView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Side by Side runs a second device or a companion app against the same
//  loopback tunnel. This page shows the two ends and checks that the EMProxy
//  port answers.
//

import SwiftUI

struct SideBySideView: View {
    @ObservedObject var pairing: PairingController
    @StateObject private var probe = LoopbackProbe()
    @State private var exported: ExtraToolsExportedProfile?
    @State private var exportError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .sideBySide)

                tunnelCard
                endsCard
                actionsCard
                stepsCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Side by Side")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { pairing.refresh() }
        .sheet(item: $exported) { item in
            ExtraToolsShareSheet(items: [item.url])
        }
        .alert(
            "Could not export Loopback.conf",
            isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private var tunnelCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: statusSymbol)
                        .font(.system(size: 30))
                        .foregroundStyle(statusColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(statusTitle)
                            .font(ExtraToolsTheme.titleFont())
                        Text(statusDetail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                Divider()

                ExtraToolsValueRow(title: "EMProxy endpoint", value: "127.0.0.1:51820")
                ExtraToolsValueRow(title: "Tunnel address", value: "10.7.0.10/24")
            }
        }
    }

    private var endsCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("The two ends")
                    .font(ExtraToolsTheme.titleFont())

                endRow(
                    symbol: "iphone",
                    title: "This device",
                    detail: "Runs the tunnel, the built-in SideStore and Extra Tools.",
                    tint: .blue
                )
                Divider()
                endRow(
                    symbol: "ipad.and.iphone",
                    title: "Second device",
                    detail: "Joins the same WireGuard network and reaches this device's tunnel address.",
                    tint: .teal
                )
                Divider()
                ExtraToolsValueRow(
                    title: "Pairing",
                    value: pairing.isReadyForSideStore ? "Paired" : "No pairing file",
                    valueColor: pairing.isReadyForSideStore ? ExtraToolsTheme.success : ExtraToolsTheme.warning
                )
            }
        }
    }

    private var actionsCard: some View {
        ExtraToolsCard {
            VStack(spacing: 12) {
                ExtraToolsPrimaryButton(title: "Check tunnel", systemImage: "antenna.radiowaves.left.and.right", tint: .teal) {
                    probe.check()
                }
                ExtraToolsPrimaryButton(
                    title: "Export Loopback.conf to WireGuard",
                    systemImage: "square.and.arrow.up",
                    tint: .indigo
                ) {
                    exportProfile()
                }
            }
        }
    }

    private var stepsCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Before you connect", systemImage: "list.number")
                    .font(.subheadline.weight(.semibold))
                Text("""
                1. Import Loopback.conf into WireGuard (App Store) on this device and turn the tunnel on.
                2. In the built-in SideStore, turn on EMProxy (WireGuard) Server.
                3. For a second device, import the same profile there and change its Address to 10.7.0.11/24.
                4. Put the Endpoint address of this device in both profiles.
                5. Tap Check tunnel. A green result means the port answers.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Pieces

    private func endRow(symbol: String, title: String, detail: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var statusSymbol: String {
        switch probe.state {
        case .idle: return "network"
        case .checking: return "arrow.triangle.2.circlepath"
        case .reachable: return "checkmark.circle.fill"
        case .unreachable: return "xmark.octagon.fill"
        }
    }

    private var statusColor: Color {
        switch probe.state {
        case .idle: return .secondary
        case .checking: return .accentColor
        case .reachable: return ExtraToolsTheme.success
        case .unreachable: return ExtraToolsTheme.warning
        }
    }

    private var statusTitle: String {
        switch probe.state {
        case .idle: return "Not checked yet"
        case .checking: return "Checking the tunnel…"
        case .reachable: return "Tunnel is up"
        case .unreachable: return "Tunnel is not answering"
        }
    }

    private var statusDetail: String {
        switch probe.state {
        case .idle: return "Tap Check tunnel to test 127.0.0.1:51820."
        case .checking: return "Waiting for a TCP answer."
        case .reachable: return "EMProxy accepted the connection."
        case .unreachable(let reason): return reason
        }
    }

    private func exportProfile() {
        do {
            exported = ExtraToolsExportedProfile(url: try WireGuardExport.exportLoopbackConf())
        } catch {
            exportError = error.localizedDescription
        }
    }
}
