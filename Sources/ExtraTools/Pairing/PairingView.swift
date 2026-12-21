//
//  PairingView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI
import UniformTypeIdentifiers

struct PairingView: View {
    @ObservedObject var controller: PairingController
    @StateObject private var selfPairing = SelfPairingService()
    @State private var showsImporter = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .pairing)

                statusCard
                generateCard
                actionsCard
                if !controller.files.isEmpty {
                    filesCard
                }
                locationCard
                explainerCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Pairing")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: [.propertyList, .xml, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    controller.importFile(at: url)
                }
            case .failure(let error):
                controller.errorMessage = error.localizedDescription
            }
        }
        .alert(
            "Pairing",
            isPresented: Binding(
                get: { controller.errorMessage != nil },
                set: { if !$0 { controller.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { controller.errorMessage = nil }
        } message: {
            Text(controller.errorMessage ?? "")
        }
        .onAppear { controller.refresh() }
        .onChange(of: selfPairing.state) { _, newState in
            if newState == .done { controller.refresh() }
        }
    }

    private var statusCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: controller.isReadyForSideStore ? "checkmark.seal.fill" : "seal")
                        .font(.system(size: 34))
                        .foregroundStyle(controller.isReadyForSideStore ? ExtraToolsTheme.success : ExtraToolsTheme.warning)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(controller.isReadyForSideStore ? "Paired" : "Pairing file needed")
                            .font(ExtraToolsTheme.titleFont())
                        Text(controller.isReadyForSideStore
                             ? "Ready for SideStore"
                             : "Generate a record on this device, or import one.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                Divider()

                ExtraToolsValueRow(
                    title: "SideStore sees",
                    value: controller.files.isEmpty ? "No file yet" : "\(controller.files.count) file\(controller.files.count == 1 ? "" : "s")",
                    valueColor: controller.files.isEmpty ? ExtraToolsTheme.warning : ExtraToolsTheme.success
                )

                if let last = controller.lastAction {
                    Text(last)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var generateCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Self-pair on this device")
                    .font(ExtraToolsTheme.titleFont())

                Text("Extra Tools asks the on-device tunnel for a new pair record and saves it where SideStore reads it. No computer is needed after the first sideload.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if selfPairing.state.isBusy {
                    ProgressView()
                    Text(selfPairing.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !selfPairing.detail.isEmpty {
                    Text(selfPairing.detail)
                        .font(.caption)
                        .foregroundStyle(selfPairing.state == .done ? ExtraToolsTheme.success : ExtraToolsTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if selfPairing.state.isBusy {
                    ExtraToolsPrimaryButton(title: "Stop", systemImage: "stop.circle", tint: .red) {
                        selfPairing.cancel()
                    }
                } else {
                    ExtraToolsPrimaryButton(
                        title: controller.isReadyForSideStore ? "Re-pair on this device" : "Generate pairing on this device",
                        systemImage: "link.badge.plus",
                        tint: .blue
                    ) {
                        selfPairing.generate()
                    }
                }
            }
        }
    }

    private var actionsCard: some View {
        ExtraToolsCard {
            VStack(spacing: 12) {
                ExtraToolsPrimaryButton(
                    title: "Import pairing file",
                    systemImage: "square.and.arrow.down",
                    tint: .blue
                ) {
                    showsImporter = true
                }

                ExtraToolsPrimaryButton(
                    title: "Use in SideStore",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .teal,
                    isEnabled: !controller.files.isEmpty
                ) {
                    controller.useInSideStore()
                }

                Text("Use in SideStore copies the saved file again and asks SideStore to reload. Quit the built-in SideStore before you re-pair if it is open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var filesCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Saved pairing files")
                    .font(ExtraToolsTheme.titleFont())

                ForEach(controller.files) { file in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            ExtraToolsStatusPill(text: file.kind.displayName, systemImage: "doc.badge.gearshape", tint: .blue)
                            Spacer(minLength: 8)
                            ShareLink(item: file.url) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("Share pairing file")
                        }
                        Text("\(file.sizeText) · \(file.modifiedText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let udid = file.deviceUDID {
                            Text(udid)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    if file.kind != controller.files.last?.kind {
                        Divider()
                    }
                }

                ExtraToolsPrimaryButton(title: "Remove pairing files", systemImage: "trash", tint: .red) {
                    controller.removeAll()
                }
            }
        }
    }

    private var locationCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("SideStore container", systemImage: "folder")
                    .font(.subheadline.weight(.semibold))
                Text(controller.sideStorePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var explainerCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("How pairing works here", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                Text("""
                A pairing file is made once. After the first sideload you do not need a computer. \
                Generate it on this device, import one you already have, or share it from another device. \
                Extra Tools saves it where SideStore reads it, so you do not set it up twice.

                The on-device generator writes the lockdown record, PairingFile_Lockdown.plist. \
                The RemotePairing record needs the tunnel's remote pairing service. Keep the file private: \
                it can pair this device. It is stored with file protection and never written to UserDefaults.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
