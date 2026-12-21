//
//  PairingStore.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  One pairing file for the whole host. The built-in SideStore keeps its data
//  in `<LC home>/Documents/SideStore`, and its pairing files live in that
//  container's Documents folder. Extra Tools writes there first, keeps a mirror
//  in its own Documents folder for safe keeping, and then posts a Darwin
//  notification so SideStore can reload without a restart.
//

import Foundation
import CoreFoundation

extension Notification.Name {
    static let extraToolsPairingDidChange = Notification.Name("ExtraToolsPairingDidChange")
}

final class PairingStore {
    static let shared = PairingStore()

    /// Darwin notification name. SideStore rebuilds its pairing state when it
    /// sees this name; a relaunch of the host also picks the change up.
    static let pairingChangedNotification = CFNotificationName(
        "com.SideStore.PairingFileChanged" as CFString
    )

    private let fileManager = FileManager.default

    private init() { }

    // MARK: - Locations

    var hostDocuments: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// A second copy that survives a SideStore container reset.
    var mirrorDirectory: URL {
        hostDocuments.appendingPathComponent("ExtraTools/Pairing", isDirectory: true)
    }

    /// SideStore's Documents folder inside the LiveContainer host.
    ///
    /// LiveContainer sets `LC_HOME_PATH` and gives the built-in SideStore the
    /// folder `<LC home>/Documents/SideStore` as its home. Its Documents folder
    /// is either that home plus `Documents`, or the home itself.
    var sideStoreDocumentsCandidates: [URL] {
        guard let raw = getenv("LC_HOME_PATH") else { return [] }
        let home = URL(fileURLWithPath: String(cString: raw), isDirectory: true)
        let sideStoreHome = home.appendingPathComponent("Documents/SideStore", isDirectory: true)
        return [
            sideStoreHome.appendingPathComponent("Documents", isDirectory: true),
            sideStoreHome,
        ]
    }

    /// The folder SideStore reads. Picks a folder that already holds a pairing
    /// file, then a folder that exists, then the first candidate.
    var sideStoreDocuments: URL? {
        let candidates = sideStoreDocumentsCandidates
        if let withFile = candidates.first(where: { candidate in
            PairingFileKind.allCases.contains { kind in
                fileManager.fileExists(atPath: candidate.appendingPathComponent(kind.fileName).path)
            }
        }) {
            return withFile
        }
        if let existing = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }) {
            return existing
        }
        return candidates.first
    }

    /// Where the "Use in SideStore" action writes. Shown in the UI.
    var sideStoreTargetDescription: String {
        sideStoreDocuments?.path ?? "SideStore container not found. Open SideStore once, then try again."
    }

    // MARK: - Read

    func installedFiles() -> [PairingFileInfo] {
        var infos: [PairingFileInfo] = []
        for kind in PairingFileKind.allCases {
            if let info = fileInfo(for: kind) {
                infos.append(info)
            }
        }
        return infos
    }

    private func fileInfo(for kind: PairingFileKind) -> PairingFileInfo? {
        let directories = [sideStoreDocuments, mirrorDirectory].compactMap { $0 }
        for directory in directories {
            let url = directory.appendingPathComponent(kind.fileName)
            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { continue }
            let data = (try? Data(contentsOf: url)) ?? Data()
            let inspection = PairingFileParser.inspect(data)
            return PairingFileInfo(
                kind: kind,
                url: url,
                modified: (attributes[.modificationDate] as? Date) ?? Date.distantPast,
                bytes: (attributes[.size] as? NSNumber)?.intValue ?? 0,
                deviceUDID: inspection?.deviceUDID
            )
        }
        return nil
    }

    func data(for kind: PairingFileKind) -> Data? {
        let directories = [sideStoreDocuments, mirrorDirectory].compactMap { $0 }
        for directory in directories {
            let url = directory.appendingPathComponent(kind.fileName)
            if let data = try? Data(contentsOf: url) {
                return data
            }
        }
        return nil
    }

    // MARK: - Write

    /// Validates a file, then writes it to SideStore and to the mirror.
    @discardableResult
    func install(_ data: Data, kind: PairingFileKind) throws -> PairingFileInfo {
        guard PairingFileParser.inspect(data) != nil else {
            throw PairingFileError.notAPairingFile
        }

        do {
            try ensureDirectory(mirrorDirectory)
            try write(data, to: mirrorDirectory.appendingPathComponent(kind.fileName))

            if let sideStoreDocuments = self.sideStoreDocuments {
                try ensureDirectory(sideStoreDocuments)
                try write(data, to: sideStoreDocuments.appendingPathComponent(kind.fileName))
            }
        } catch let error as PairingFileError {
            throw error
        } catch {
            throw PairingFileError.writeFailed(error.localizedDescription)
        }

        notifySideStore()
        return fileInfo(for: kind) ?? PairingFileInfo(
            kind: kind,
            url: mirrorDirectory.appendingPathComponent(kind.fileName),
            modified: Date(),
            bytes: data.count,
            deviceUDID: PairingFileParser.inspect(data)?.deviceUDID
        )
    }

    /// Copies the mirror back over SideStore. This is the "Re-pair" action.
    @discardableResult
    func pushMirrorToSideStore() throws -> Int {
        guard let sideStoreDocuments = self.sideStoreDocuments else {
            throw PairingFileError.writeFailed("SideStore is not set up yet. Open SideStore once first.")
        }
        try ensureDirectory(sideStoreDocuments)

        var written = 0
        for kind in PairingFileKind.allCases {
            guard let data = data(for: kind), PairingFileParser.inspect(data) != nil else { continue }
            try write(data, to: sideStoreDocuments.appendingPathComponent(kind.fileName))
            written += 1
        }
        guard written > 0 else {
            throw PairingFileError.notAPairingFile
        }
        notifySideStore()
        return written
    }

    func remove(kind: PairingFileKind) throws {
        for directory in [sideStoreDocuments, mirrorDirectory].compactMap({ $0 }) {
            let url = directory.appendingPathComponent(kind.fileName)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
        notifySideStore()
    }

    func removeAll() throws {
        for kind in PairingFileKind.allCases {
            try remove(kind: kind)
        }
    }

    // MARK: - SideStore reload

    /// Tells SideStore, in its own process, that the pairing file changed.
    /// Both the Darwin notification and the in-process notification go out, so
    /// a listener in either place sees the change. SideStore also reads the file
    /// again the next time it needs the tunnel.
    func notifySideStore() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Self.pairingChangedNotification,
            nil,
            nil,
            true
        )
        NotificationCenter.default.post(name: .extraToolsPairingDidChange, object: nil)
    }

    // MARK: - Helpers

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
