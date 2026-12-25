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
    @State private var showsImporter = false
    @State private var showsResetConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .pairing)

                statusCard
                VPNModeCard()
                WireGuardConfCard()
                SelfPairingCard(controller: controller)
                setupCard
                actionsCard
                PairingAppsCard(controller: controller)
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
        .confirmationDialog(
            "Reset / Unpair this iPhone?",
            isPresented: $showsResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset / Unpair", role: .destructive) {
                controller.removeAll(confirmed: true)
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This deletes the saved pairing files from Extra Tools and SideStore. Refreshing apps, JIT-less handoff, entitlements and Location stop working until you pair or import a file again. Nothing removes the pairing automatically.")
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
                             : "Finish SideStore pairing, or import one file.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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

    private var setupCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Get the pairing file")
                    .font(ExtraToolsTheme.titleFont())

                Text("""
                On iOS 27, use Pair this iPhone above. On earlier versions, make a remote \
                pairing file on a computer and import it below, or finish SideStore's own setup \
                and tap Refresh.

                The pairing file and the tunnel are separate. Pick WireGuard or LocalDevVPN above, \
                then use Check tunnel on Location to see whether it answers.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                ExtraToolsPrimaryButton(title: "Refresh", systemImage: "arrow.clockwise", tint: .blue) {
                    controller.refresh()
                }

                Text("Already have a file from another device? Import it below.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

                Text("Use in SideStore copies the saved file again. SideStore reads it at its next launch, so quit it first if it is open.")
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

                ExtraToolsPrimaryButton(title: "Reset / Unpair pairing files", systemImage: "trash", tint: .red) {
                    showsResetConfirmation = true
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
                A pairing file is made once and kept. After the first sideload you do not need a computer. \
                Import the file SideStore already made, import one you keep elsewhere, or self-pair. Extra \
                Tools saves it where SideStore reads it, keeps a protected mirror, and reuses the saved file \
                for refreshes, JIT-less handoff, entitlements and Location.

                Refreshing, launching or closing Extra Tools never unpairs or deletes the file. Only the \
                Reset / Unpair button with confirmation removes it.

                PairingFile_RemoteRP.plist and PairingFile_Lockdown.plist are both accepted. Keep the \
                file private: it can pair this device. It is stored with file protection and never \
                written to UserDefaults.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
