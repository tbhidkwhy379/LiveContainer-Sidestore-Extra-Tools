//
//  JITView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  JIT is owned by LiveContainer: the host decides, at launch, whether a guest
//  app gets JIT and which enabler it uses. Extra Tools does not start a second
//  debugger. It shows the state of the pieces JIT needs and sends the user to
//  the host's own settings and diagnosis screen.
//

import SwiftUI

struct JITView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @StateObject private var probe = LoopbackProbe()
    @State private var showsDiagnosis = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .jit)

                stateCard
                actionsCard
                stepsCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("JIT")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsDiagnosis) {
            NavigationStack {
                LCJITLessDiagnoseView()
                    .navigationTitle("JIT-Less Mode")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showsDiagnosis = false }
                        }
                    }
            }
        }
    }

    private var stateCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.horizontal.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.orange)
                    Text("JIT is set by LiveContainer")
                        .font(ExtraToolsTheme.titleFont())
                    Spacer(minLength: 0)
                }

                Divider()

                ExtraToolsValueRow(title: "Tunnel", value: tunnelText)
                ExtraToolsValueRow(title: "JIT-Less Mode", value: "Set in LiveContainer settings")
                ExtraToolsValueRow(title: "Debugger", value: "Not started by Extra Tools")
            }
        }
    }

    private var actionsCard: some View {
        ExtraToolsCard {
            VStack(spacing: 12) {
                ExtraToolsPrimaryButton(title: "Check tunnel", systemImage: "antenna.radiowaves.left.and.right", tint: .orange) {
                    probe.check()
                }
                ExtraToolsPrimaryButton(title: "Open JIT-Less diagnosis", systemImage: "stethoscope", tint: .pink) {
                    showsDiagnosis = true
                }
                ExtraToolsPrimaryButton(title: "Open LiveContainer settings", systemImage: "gearshape", tint: .gray) {
                    sharedModel.selectedTab = .settings
                }
            }
        }
    }

    private var stepsCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("How JIT is enabled", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                Text("""
                LiveContainer turns JIT on when it launches a guest app. Pick the \
                enabler in LiveContainer › Settings, or use JIT-Less Mode when the \
                device cannot attach a debugger.

                The tunnel must be up first. Extra Tools never starts a second \
                debugger on the same process.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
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
}
