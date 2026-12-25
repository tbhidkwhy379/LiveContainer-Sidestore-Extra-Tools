//
//  WireGuardExport.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import SwiftUI
import UIKit

struct ExtraToolsExportedProfile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

enum WireGuardExport {
    /// `Loopback.conf` is copied into the host bundle at build time.
    static var loopbackConfURL: URL? {
        Bundle.main.url(forResource: "Loopback", withExtension: "conf")
    }

    static var isBundled: Bool { loopbackConfURL != nil }

    /// Hand a `.conf` file with the name WireGuard expects to the share sheet.
    static func exportLoopbackConf() throws -> URL {
        guard let source = loopbackConfURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("Loopback.conf")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        // copyItem keeps the bundle file's date; stamp it so "Last export" is
        // the time of this export.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
        return destination
    }

    /// Wall-clock time of the last export, if the user exported before.
    static var lastExportText: String? {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("Loopback.conf")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path),
              let date = attributes[.modificationDate] as? Date
        else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// A share sheet, so the profile reaches the WireGuard app.
struct ExtraToolsShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}
