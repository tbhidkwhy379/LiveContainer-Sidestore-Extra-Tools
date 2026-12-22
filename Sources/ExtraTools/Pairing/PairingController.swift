//
//  PairingController.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import Foundation
import SwiftUI

@MainActor
final class PairingController: ObservableObject {
    @Published private(set) var files: [PairingFileInfo] = []
    @Published private(set) var sideStorePath: String = ""
    @Published var errorMessage: String?
    @Published var lastAction: String?
    /// Cached by `refresh()`, so view updates do not hit the file system.
    @Published private(set) var isReadyForSideStore = false

    private let store = PairingStore.shared

    func refresh() {
        files = store.installedFiles()
        sideStorePath = store.sideStoreTargetDescription
        isReadyForSideStore = !files.isEmpty
            && store.sideStoreDocuments.map { FileManager.default.fileExists(atPath: $0.path) } == true
    }

    /// Generates a pairing file on-device (iOS 27+ self-pairing). Falls back to
    /// an error in unsigned builds where the private APIs are unavailable.
    func generateOnDevice() {
        Task { @MainActor in
            do {
                let result = try await OnDevicePairing.makeGenerator().generatePairingFile()
                try store.install(result.data, kind: result.kind)
                lastAction = "Generated \(result.kind.displayName) pairing file on-device."
                errorMessage = nil
                refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Imports a pairing file from the document picker or a share.
    func importFile(at url: URL) {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer {
            if needsScope { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let data = try Data(contentsOf: url)
            guard let inspection = PairingFileParser.inspect(data) else {
                throw PairingFileError.notAPairingFile
            }
            try store.install(data, kind: inspection.kind)
            lastAction = "Imported \(inspection.kind.displayName) pairing file."
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Copies the stored pairing file into SideStore again and reloads it.
    func useInSideStore() {
        do {
            let count = try store.pushMirrorToSideStore()
            lastAction = "SideStore now uses \(count) saved pairing file\(count == 1 ? "" : "s")."
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeAll() {
        do {
            try store.removeAll()
            lastAction = "Pairing files removed."
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
