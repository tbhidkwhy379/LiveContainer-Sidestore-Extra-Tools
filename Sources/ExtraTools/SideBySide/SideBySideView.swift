//
//  SideBySideView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Same-Wi-Fi sideloading: find the other iPhone by Bonjour or by its Wi-Fi IP,
//  find an open transfer port, check the pairing file and the loopback tunnel,
//  then send an `.ipa` with real byte progress.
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
    @State private var manualIP = ""
    @State private var manualPort = ""
    @State private var knowsTargetIP = false
    @State private var targetIP = ""
    @State private var receiverlessMessage: String?
    @State private var showsTutorial = true
    /// Observed here so the tunnel hint updates when the picker changes.
    @AppStorage(VPNMode.storageKey) private var vpnMode = VPNMode.wireGuard.rawValue

    private var connectedPeer: NearbyPeer? { nearby.connectedPeer }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .sideBySide)

                discoveryCard
                manualCard
                receiverlessCard
                reachabilityCard
                pairingCard
                tutorialCard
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
                    let staged = try IPAInstaller.stage(url)
                    installer.cancel()
                    // Each staged copy is a full .ipa; drop the one it replaces.
                    if let previous = stagedIPA {
                        try? FileManager.default.removeItem(at: previous)
                    }
                    stagedIPA = staged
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

    // MARK: - Discovery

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
                         ? "Open Side by Side on the other iPhone and keep both devices on the same Wi-Fi network."
                         : "Start the search to look for another iPhone on this Wi-Fi network.")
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
                        title: nearby.state.isSearching ? "Searching…" : "Search this Wi-Fi",
                        systemImage: "wifi",
                        tint: .teal,
                        isEnabled: !nearby.state.isSearching
                    ) {
                        nearby.start()
                    }

                    if connectedPeer != nil {
                        ExtraToolsPrimaryButton(title: "Disconnect", systemImage: "xmark.circle", tint: .gray) {
                            nearby.disconnect()
                        }
                    }
                }

                Text("The other iPhone must run this host with the receiver. This build sends the file; it does not sign it on the other side.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var manualCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Connect by Wi-Fi IP")
                    .font(ExtraToolsTheme.titleFont())

                Text("On the other iPhone open Settings › Wi-Fi, tap the network and copy the IP Address. Type it here when Bonjour finds nothing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    TextField("192.168.1.20", text: $manualIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())

                    TextField("Port", text: $manualPort)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                }

                Text("Leave Port empty to let Extra Tools find an open transfer port on that iPhone.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                ExtraToolsPrimaryButton(
                    title: nearby.isScanning ? "Searching ports…" : "Connect by IP",
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                    tint: .teal,
                    isEnabled: !manualIP.isEmpty && !nearby.isScanning
                ) {
                    let port = UInt16(manualPort)
                    nearby.connectManually(host: manualIP, port: port)
                }
            }
        }
    }

    private var receiverlessCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Side by Side without a receiver app")
                    .font(ExtraToolsTheme.titleFont())

                Text("The other iPhone does not need Extra Tools or any receiver app installed. It uses iOS's own pairing services.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("I know the other iPhone's IP address", isOn: $knowsTargetIP)

                if knowsTargetIP {
                    TextField("192.168.1.20", text: $targetIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())

                    ExtraToolsPrimaryButton(
                        title: "Probe port 62078",
                        systemImage: "waveform.path.ecg",
                        tint: .orange,
                        isEnabled: !targetIP.isEmpty
                    ) {
                        Task {
                            let ok = await LockdownPortProbe.probe(host: targetIP)
                            receiverlessMessage = ok
                                ? "Port 62078 answers."
                                : "Port 62078 did not answer. Try Remote Pairing instead."
                        }
                    }

                    Text("Probe port 62078 first (fast timeout), then run a lockdown Pair. The Trust card shows only once lockdownd answers. A fresh HostID (UUID) is used per run.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if IOSVersion.isIOS27OrLater {
                        Text("No IP: the other iPhone pairs from its own Settings (Remote Pairing). A fresh UUID identifier is used per run, and the pairing record is remembered in memory for retries.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Below iOS 27 an IP address is required for lockdown pairing.")
                            .font(.caption)
                            .foregroundStyle(ExtraToolsTheme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let msg = receiverlessMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Pairing records are written into the target app's container (house_arrest) without sending this phone's Apple ID certificate. Private pairing APIs are isolated behind ReceiverlessPairingEngine; unsigned builds use a stub.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var reachabilityCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Network status")
                    .font(ExtraToolsTheme.titleFont())

                ExtraToolsValueRow(
                    title: "Wi-Fi discovery",
                    value: nearby.state.isSearching ? "Searching" : "Idle",
                    valueColor: nearby.state.isSearching ? ExtraToolsTheme.success : .secondary
                )
                ExtraToolsValueRow(
                    title: "Other iPhone",
                    value: reachabilityText,
                    valueColor: reachabilityColor
                )
                ExtraToolsValueRow(
                    title: "Pairing file",
                    value: pairing.isReadyForSideStore ? "Paired" : "Not ready",
                    valueColor: pairing.isReadyForSideStore ? ExtraToolsTheme.success : ExtraToolsTheme.warning
                )
                ExtraToolsValueRow(title: "Loopback tunnel", value: tunnelText, valueColor: tunnelColor)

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

    // MARK: - Pairing

    private var pairingCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Pairing and tunnel")
                    .font(ExtraToolsTheme.titleFont())

                Text("Both iPhones need a pairing file for this device, and a loopback tunnel for SideStore.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VPNModePicker()

                Text((VPNMode(rawValue: vpnMode) ?? .wireGuard).pairingHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var tutorialCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showsTutorial.toggle() }
                } label: {
                    HStack {
                        Label("Pairing file tutorial", systemImage: "graduationcap")
                            .font(ExtraToolsTheme.titleFont())
                        Spacer(minLength: 8)
                        Image(systemName: showsTutorial ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)

                if showsTutorial {
                    tutorialStep(
                        1,
                        "Get the file onto the other iPhone.",
                        "Make the pairing file on a paired computer with `idevicepair pair`, or let SideStore make it on that phone. Then move it with AirDrop or the Files app."
                    )
                    tutorialStep(
                        2,
                        "Put it in Documents.",
                        "In the Files app, open On My iPhone › this host › Documents, and copy PairingFile_RemoteRP.plist or PairingFile_Lockdown.plist there. You can also share the file to this app from AirDrop."
                    )
                    tutorialStep(
                        3,
                        "Trust the file.",
                        "Open Extra Tools › Pairing, tap Refresh, check the device ID, then tap Use in SideStore. The copy goes to the built-in SideStore's Documents folder."
                    )
                    tutorialStep(
                        4,
                        "Check the tunnel.",
                        "Turn on the tunnel for your chosen mode, then tap Check tunnel. A green check means the loopback server answers."
                    )
                }
            }
        }
    }

    private func tutorialStep(_ number: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.teal.gradient, in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - File and install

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
            }
        }
    }

    private var installCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Send")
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
                        title: "Send to the other iPhone",
                        systemImage: "arrow.up.forward.app",
                        tint: .teal,
                        isEnabled: stagedIPA != nil && connectedPeer != nil
                    ) {
                        startInstall()
                    }
                }
            }
        }
    }

    // MARK: - Rows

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
                Text(peer.port == 0 ? "\(peer.host) · port found on connect" : "\(peer.host):\(peer.port)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                nearby.connect(to: peer)
            } label: {
                Text(connectedPeer == peer ? "Connected" : "Connect")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.teal.opacity(0.14), in: Capsule())
                    .foregroundStyle(.teal)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Text

    private var discoveryTitle: String {
        if let peer = connectedPeer { return "Connected to \(peer.name)" }
        if case .failed = nearby.state { return "Discovery stopped" }
        if !nearby.peers.isEmpty { return "iPhones on this Wi-Fi" }
        return nearby.state.isSearching ? "Searching…" : "Not searching"
    }

    private var discoverySymbol: String {
        if connectedPeer != nil { return "checkmark.circle.fill" }
        if case .failed = nearby.state { return "xmark.octagon.fill" }
        return nearby.peers.isEmpty ? "dot.radiowaves.left.and.right" : "iphone.radiowaves.left.and.right"
    }

    private var discoveryColor: Color {
        if connectedPeer != nil { return ExtraToolsTheme.success }
        if case .failed = nearby.state { return ExtraToolsTheme.warning }
        return .teal
    }

    private var reachabilityText: String {
        switch nearby.reachability {
        case .unknown: return "Not checked"
        case .checking(let text): return text
        case .reachable(let text): return text
        case .unreachable(let text): return text
        }
    }

    private var reachabilityColor: Color {
        switch nearby.reachability {
        case .reachable: return ExtraToolsTheme.success
        case .unreachable: return ExtraToolsTheme.warning
        default: return .secondary
        }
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
            return connectedPeer == nil
                ? "Find the other iPhone first, then choose an .ipa."
                : "Choose an .ipa, then send it to \(connectedPeer?.name ?? "the other iPhone")."
        case .sending:
            return "Sending \(installer.fileName)…"
        case .finished:
            return "\(installer.fileName) reached the other iPhone."
        case .failed(let reason):
            return reason
        }
    }

    // MARK: - Actions

    private func startInstall() {
        guard let stagedIPA, let peer = connectedPeer else { return }
        installer.install(stagedFile: stagedIPA, to: peer)
    }

    private func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
