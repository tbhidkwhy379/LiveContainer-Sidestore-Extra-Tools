//
//  WireGuardConfCard.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WireGuardConfCard: View {
    @State private var confFiles: [URL] = []
    @State private var selectedName: String = UserDefaults.standard.string(forKey: "ExtraToolsWireGuardConf") ?? ""
    @State private var showsImporter = false
    @State private var showsViewer = false
    @State private var viewedText = ""
    @State private var exported: ExtraToolsExportedProfile?
    @State private var errorMessage: String?

    private var storageDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ExtraTools/WireGuard", isDirectory: true)
    }

    var body: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("WireGuard .conf", systemImage: "doc.text")
                        .font(ExtraToolsTheme.titleFont())
                    Spacer(minLength: 8)
                    ExtraToolsStatusPill(text: "\(confFiles.count) file\(confFiles.count == 1 ? "" : "s")", systemImage: "doc", tint: .teal)
                }

                if confFiles.isEmpty {
                    Text("No .conf files yet. Import one or export the bundled Loopback.conf.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(confFiles, id: \.self) { url in
                        Button {
                            selectedName = url.lastPathComponent
                            UserDefaults.standard.set(selectedName, forKey: "ExtraToolsWireGuardConf")
                        } label: {
                            HStack {
                                Image(systemName: selectedName == url.lastPathComponent ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedName == url.lastPathComponent ? .teal : .secondary)
                                Text(url.lastPathComponent)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                Button("View") {
                                    viewedText = (try? String(contentsOf: url)) ?? ""
                                    showsViewer = true
                                }
                                .font(.caption)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 12) {
                    Button("Import .conf") { showsImporter = true }
                        .font(.subheadline)
                    Button("Save / Export") { exportSelected() }
                        .font(.subheadline)
                        .disabled(confFiles.isEmpty)
                }
                .foregroundStyle(.teal)

                if let loopback = WireGuardExport.loopbackConfURL {
                    Button("Export bundled Loopback.conf") {
                        do {
                            exported = ExtraToolsExportedProfile(url: try WireGuardExport.exportLoopbackConf())
                            refresh()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.teal)
                    _ = loopback
                }
            }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [UTType(filenameExtension: "conf") ?? .plainText], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $showsViewer) {
            NavigationStack {
                ScrollView {
                    Text(viewedText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle("WireGuard .conf")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showsViewer = false }
                    }
                }
            }
        }
        .sheet(item: $exported) { item in
            ExtraToolsShareSheet(items: [item.url])
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let urls = (try? FileManager.default.contentsOfDirectory(at: storageDirectory, includingPropertiesForKeys: nil)) ?? []
        confFiles = urls.filter { $0.pathExtension.lowercased() == "conf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        if selectedName.isEmpty, let first = confFiles.first {
            selectedName = first.lastPathComponent
            UserDefaults.standard.set(selectedName, forKey: "ExtraToolsWireGuardConf")
        }
    }

    private func importFiles(_ urls: [URL]) {
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let destination = storageDirectory.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                try? FileManager.default.removeItem(at: destination)
            }
            try? FileManager.default.copyItem(at: url, to: destination)
        }
        refresh()
    }

    private func exportSelected() {
        guard let url = confFiles.first(where: { $0.lastPathComponent == selectedName }) ?? confFiles.first else { return }
        do {
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
            exported = ExtraToolsExportedProfile(url: destination)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
