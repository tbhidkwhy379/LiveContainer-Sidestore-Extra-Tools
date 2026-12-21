//
//  SideBySideView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Nearby sideloading: find another iPhone on the same network, check that the
//  pairing file is ready, pick an `.ipa`, and send it to that device.
//

import SwiftUI
import UniformTypeIdentifiers

struct SideBySideView: View {
    @ObservedObject var pairing: PairingController
    @StateObject private var nearby = NearbySession()
    @StateObject private var installer = IPAInstaller()
    @StateObject private var probe = LoopbackProbe()

    @State private var showsPicker = false
    @State private var stagedIPA: URL?
    @State private var message: String?
    @State private var peerPort = "51820"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .sideBySide)

                discoveryCard
                pairingCard
                fileCard
                installCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Side by Side")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            nearby.start()
            pairing.refresh()
        }
        .onDisappear {
            nearby.stop()
            installer.cancel()
        }
        .fileImporter(
            isPresented: $showsPicker,
            allowedContentTypes: [.ipaArchive, .archive, .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    stagedIPA = try IPAInstaller.stage(url)
                    installer.cancel()
                } catch {
                    message = error.localizedDescription
                }
            case .failure(let error):
                message = error.localizedDescription
            }
        }
        .alert(
            "Side by Side",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - Cards

    private var discoveryCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: discoverySymbol)
                        .font(.system(size: 30))
                        .foregroundStyle(discoveryColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(discoveryTitle)
                            .font(ExtraToolsTheme.titleFont())
                        Text(nearby.connectionText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                Divider()

                if nearby.peers.isEmpty {
                    Text(nearby.state.isSearching
                         ? "Open Extra Tools on the other iPhone and keep both devices on the same Wi-Fi network."
                         : "Start the search to look for another iPhone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(nearby.peers) { peer in
                        peerRow(peer)
                        if peer.id != nearby.peers.last?.id { Divider() }
                    }
                }

                HStack(spacing: 12) {
                    ExtraToolsPrimaryButton(
                        title: nearby.state.isSearching ? "Searching…" : "Search for devices",
                        systemImage: "antenna.radiowaves.left.and.right",
                        tint: .teal,
                        isEnabled: !nearby.state.isSearching
                    ) {
                        nearby.start()
                    }

                    if nearby.connectedPeer != nil {
                        ExtraToolsPrimaryButton(title: "Disconnect", systemImage: "xmark.circle", tint: .gray) {
                            nearby.disconnect()
                        }
                    }
                }
            }
        }
    }

    private var pairingCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pairing check")
                    .font(ExtraToolsTheme.titleFont())

                ExtraToolsValueRow(
                    title: "Pairing file",
                    value: pairing.isReadyForSideStore ? "Paired" : "Not ready",
                    valueColor: pairing.isReadyForSideStore ? ExtraToolsTheme.success : ExtraToolsTheme.warning
                )
                ExtraToolsValueRow(title: "EMProxy tunnel", value: tunnelText, valueColor: tunnelColor)

                Text("The receiver needs a pairing file for this device. Both sides can use the file from Extra Tools › Pairing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    ExtraToolsPrimaryButton(title: "Check tunnel", systemImage: "waveform.path.ecg", tint: .orange) {
                        probe.check()
                    }
                    NavigationLink(value: ExtraTool.pairing) {
                        Label("Open Pairing", systemImage: "link.badge.plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.blue.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var fileCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Install package")
                    .font(ExtraToolsTheme.titleFont())

                if let stagedIPA {
                    Label(stagedIPA.lastPathComponent, systemImage: "shippingbox")
                        .font(.subheadline)
                        .lineLimit(1)
                } else {
                    Text("No .ipa selected.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ExtraToolsPrimaryButton(title: "Choose .ipa", systemImage: "doc.badge.plus", tint: .indigo) {
                    showsPicker = true
                }

                HStack(spacing: 10) {
                    Text("Port")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("51820", text: $peerPort)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 100)
                }
            }
        }
    }

    private var installCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Install")
                    .font(ExtraToolsTheme.titleFont())

                Text(installStatusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if installer.state == .sending || installer.progress > 0 {
                    ProgressView(value: installer.progress)
                    Text("\(formatted(installer.sentBytes)) of \(formatted(installer.totalBytes))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                if installer.state.isSending {
                    ExtraToolsPrimaryButton(title: "Cancel transfer", systemImage: "stop.circle", tint: .red) {
                        installer.cancel()
                    }
                } else {
                    ExtraToolsPrimaryButton(
                        title: "Install on nearby device",
                        systemImage: "arrow.up.forward.app",
                        tint: .teal,
                        isEnabled: stagedIPA != nil && nearby.connectedPeer != nil
                    ) {
                        startInstall()
                    }
                }
            }
        }
    }

    // MARK: - Pieces

    private func peerRow(_ peer: NearbyPeer) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.teal)
                .frame(width: 36, height: 36)
                .background(Color.teal.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name)
                    .font(.subheadline.weight(.semibold))
                Text(peer.localHostName)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                nearby.connect(to: peer)
            } label: {
                Text(nearby.connectedPeer == peer ? "Connected" : "Connect")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.teal.opacity(0.14), in: Capsule())
                    .foregroundStyle(.teal)
            }
            .buttonStyle(.plain)
        }
    }

    private var discoveryTitle: String {
        if let peer = nearby.connectedPeer { return "Connected to \(peer.name)" }
        if case .failed = nearby.state { return "Discovery stopped" }
        if !nearby.peers.isEmpty { return "Nearby devices" }
        return nearby.state.isSearching ? "Searching…" : "Not searching"
    }

    private var discoverySymbol: String {
        if nearby.connectedPeer != nil { return "checkmark.circle.fill" }
        if case .failed = nearby.state { return "xmark.octagon.fill" }
        return nearby.peers.isEmpty ? "dot.radiowaves.left.and.right" : "iphone.radiowaves.left.and.right"
    }

    private var discoveryColor: Color {
        if nearby.connectedPeer != nil { return ExtraToolsTheme.success }
        if case .failed = nearby.state { return ExtraToolsTheme.warning }
        return .teal
    }

    private var tunnelText: String {
        switch probe.state {
        case .idle: return "Not checked"
        case .checking: return "Checking…"
        case .reachable: return "Up"
        case .unreachable: return "Down"
        }
    }

    private var tunnelColor: Color {
        switch probe.state {
        case .reachable: return ExtraToolsTheme.success
        case .unreachable: return ExtraToolsTheme.warning
        default: return .secondary
        }
    }

    private var installStatusText: String {
        switch installer.state {
        case .idle:
            return "Choose an .ipa and connect to a nearby device."
        case .sending:
            return "Sending \(installer.fileName)…"
        case .finished:
            return "\(installer.fileName) reached the nearby device."
        case .failed(let reason):
            return reason
        }
    }

    private func startInstall() {
        guard let stagedIPA, let peer = nearby.connectedPeer else { return }
        let port = UInt16(peerPort) ?? 51820
        installer.install(stagedFile: stagedIPA, to: peer, port: port)
    }

    private func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
