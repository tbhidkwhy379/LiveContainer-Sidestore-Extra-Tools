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
//  in its own Documents folder for safe keeping. SideStore also gets a copy
//  under its legacy file name, which it migrates at launch and which selects
//  the pairing protocol.
//
//  The pairing is persistent: nothing in Extra Tools removes or overwrites it
//  after a refresh or a successful pairing. Removal only happens when the user
//  explicitly taps Reset / Unpair and confirms.
//

import Foundation

final class PairingStore {
    static let shared = PairingStore()

    private let fileManager = FileManager.default

    /// `AppConstants.Pairing.legacyPairingFileName` in SideStore.
    private static let legacyFileName = "ALTPairingFile.mobiledevicepairing"
    /// SideStore's stale reset flag. A saved file always wins over it.
    private static let sideStoreResetKey = "isPairingReset"

    private init() { }

    // MARK: - Locations

    var hostDocuments: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// A second copy that survives a SideStore container reset.
    var mirrorDirectory: URL {
        hostDocuments.appendingPathComponent("ExtraTools/Pairing", isDirectory: true)
    }

    /// Canonical location of the active remote pairing file in Extra Tools'
    /// persistent mirror. Self-pairing writes here directly.
    var remotePairingMirrorURL: URL {
        mirrorDirectory.appendingPathComponent(PairingFileKind.remoteRP.fileName)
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

    /// The SideStore copy if there is one, else the mirror.
    func url(for kind: PairingFileKind) -> URL? {
        [sideStoreDocuments, mirrorDirectory]
            .compactMap { $0?.appendingPathComponent(kind.fileName) }
            .first { fileManager.fileExists(atPath: $0.path) }
    }

    /// The saved remote pairing file used automatically by app listing,
    /// entitlements, location and SideStore operations.
    var activeRemotePairingURL: URL? {
        url(for: .remoteRP)
    }

    /// The active saved pairing file: remote pairing first, else lockdown.
    var activePairingURL: URL? {
        url(for: .remoteRP) ?? url(for: .lockdown)
    }

    var lockdownPairingURL: URL? {
        url(for: .lockdown)
    }

    func data(for kind: PairingFileKind) -> Data? {
        url(for: kind).flatMap { try? Data(contentsOf: $0) }
    }

    // MARK: - Write

    /// Validates a file, then writes it to SideStore and to the mirror.
    /// Called only by an explicit user action (pair, import, or Use in SideStore).
    func install(_ data: Data, kind: PairingFileKind) throws {
        guard PairingFileParser.inspect(data) != nil else {
            throw PairingFileError.notAPairingFile
        }

        do {
            try ensureDirectory(mirrorDirectory)
            try write(data, to: mirrorDirectory.appendingPathComponent(kind.fileName))

            if let sideStoreDocuments = self.sideStoreDocuments {
                try ensureDirectory(sideStoreDocuments)
                try write(data, to: sideStoreDocuments.appendingPathComponent(kind.fileName))
                try write(data, to: sideStoreDocuments.appendingPathComponent(Self.legacyFileName))
            }
            // Clear SideStore's stale reset flag so it sees the saved file.
            UserDefaults.standard.set(false, forKey: Self.sideStoreResetKey)
        } catch let error as PairingFileError {
            throw error
        } catch {
            throw PairingFileError.writeFailed(error.localizedDescription)
        }
    }

    /// Copies the mirror back over SideStore. This is the "Re-pair" action.
    @discardableResult
    func pushMirrorToSideStore() throws -> Int {
        guard let sideStoreDocuments = self.sideStoreDocuments else {
            throw PairingFileError.writeFailed("SideStore is not set up yet. Open SideStore once first.")
        }
        try ensureDirectory(sideStoreDocuments)

        var written = 0
        // Reversed, so a remote pairing file is written last and keeps the
        // legacy name.
        for kind in PairingFileKind.allCases.reversed() {
            guard let data = data(for: kind), PairingFileParser.inspect(data) != nil else { continue }
            try write(data, to: sideStoreDocuments.appendingPathComponent(kind.fileName))
            try write(data, to: sideStoreDocuments.appendingPathComponent(Self.legacyFileName))
            written += 1
        }
        guard written > 0 else {
            throw PairingFileError.notAPairingFile
        }
        UserDefaults.standard.set(false, forKey: Self.sideStoreResetKey)
        // Select the record SideStore loads: lockdown below iOS 26.4 or when
        // it is the only record; RemotePairing otherwise.
        let hasLockdown = data(for: .lockdown) != nil
        let hasRemote = data(for: .remoteRP) != nil
        let protocolName = (hasLockdown && (!IOSVersion.isIOS26_4OrLater || !hasRemote))
            ? "lockdown"
            : "rppairing"
        UserDefaults.standard.set(protocolName, forKey: "activePairingProtocol")
        return written
    }

    /// Explicit Reset / Unpair only. Callers must pass `confirmed: true` after
    /// the user confirms the destructive action.
    func removeAll(confirmed: Bool) throws {
        guard confirmed else {
            throw PairingFileError.confirmationRequired
        }
        let directories = [sideStoreDocuments, mirrorDirectory].compactMap { $0 }
        for name in PairingFileKind.allCases.map(\.fileName) + [Self.legacyFileName] {
            for directory in directories {
                let url = directory.appendingPathComponent(name)
                if fileManager.fileExists(atPath: url.path) {
                    try fileManager.removeItem(at: url)
                }
            }
        }
        UserDefaults.standard.set(true, forKey: Self.sideStoreResetKey)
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
