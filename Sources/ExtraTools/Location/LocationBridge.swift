//
//  LocationBridge.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Apply or clear a simulated position through the developer services, over the
//  loopback tunnel. The position holds while Extra Tools keeps the session open.
//

import SwiftUI

@MainActor
final class LocationBridge: ObservableObject {
    static let shared = LocationBridge()

    @Published private(set) var isBusy = false
    @Published private(set) var applied: String?
    @Published private(set) var cacheReady = false
    @Published private(set) var cacheStatus = "DDI cache not downloaded"

    private static let imageBase = "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/"
    private static let imageFiles = ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache"]

    private var imageFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExtraTools/DDI", isDirectory: true)
    }

    func refreshCacheState() {
        let usable = Self.imageFiles.allSatisfy { isUsable(imageFolder.appendingPathComponent($0), name: $0) }
        cacheReady = usable
        if usable {
            cacheStatus = "DDI cache ready"
        } else if FileManager.default.fileExists(atPath: imageFolder.path) {
            cacheStatus = "DDI cache incomplete or corrupted — Apply position repairs it"
        } else {
            cacheStatus = "DDI cache not downloaded"
        }
    }

    func apply(_ location: SimulatedLocation) async throws {
        guard let pairing = PairingStore.shared.activeRemotePairingURL else {
            throw BridgeError(message: "No remote pairing file yet. Open Pairing first.")
        }
        isBusy = true
        defer { isBusy = false }
        // Keep the app and the simulated location session alive in background.
        BackgroundKeepAlive.shared.begin("location")
        do {
            try await downloadImage(force: false)
            _ = try await Bridge.run([
                "op": "location_set",
                "host": Bridge.thisDevice,
                "pairing_path": pairing.path,
                "ddi_dir": imageFolder.path,
                "latitude": location.latitude,
                "longitude": location.longitude,
            ])
            applied = location.text
        } catch {
            BackgroundKeepAlive.shared.end("location")
            throw error
        }
    }

    func clear() async throws {
        isBusy = true
        defer { isBusy = false }
        _ = try await Bridge.run(["op": "location_clear"])
        BackgroundKeepAlive.shared.end("location")
        applied = nil
    }

    /// Deletes the cached developer disk image. The next Apply position
    /// downloads it again.
    func clearDDICache() {
        try? FileManager.default.removeItem(at: imageFolder)
        cacheReady = false
        cacheStatus = "DDI cache cleared. Apply position downloads it again."
    }

    /// Recovery action: delete the possibly corrupted/mismatched cached DDI
    /// and download all three files fresh.
    func redownloadDDICache() async throws {
        isBusy = true
        defer { isBusy = false }
        try await downloadImage(force: true)
    }

    private func isUsable(_ url: URL, name: String) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path),
              let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue,
              size > 0
        else {
            return false
        }
        if name == "BuildManifest.plist" {
            var format = PropertyListSerialization.PropertyListFormat.xml
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
                  plist is [String: Any]
            else {
                return false
            }
        }
        return true
    }

    /// Apple's developer disk image, needed once for developer services.
    /// Invalid or zero-byte cached files are replaced automatically.
    private func downloadImage(force: Bool) async throws {
        let fileManager = FileManager.default
        if force {
            try? fileManager.removeItem(at: imageFolder)
            cacheReady = false
            cacheStatus = "Downloading a fresh DDI cache…"
        }
        try fileManager.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        for name in Self.imageFiles {
            let target = imageFolder.appendingPathComponent(name)
            if !force && isUsable(target, name: name) { continue }
            if fileManager.fileExists(atPath: target.path) {
                try? fileManager.removeItem(at: target)
            }
            let url = URL(string: Self.imageBase + name)!
            let (file, response) = try await URLSession.shared.download(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                cacheReady = false
                cacheStatus = "DDI download failed (\(name), HTTP \(status))"
                throw BridgeError(message: "Could not download the developer disk image (\(name), HTTP \(status)). Check the network and tap Apply position again.")
            }
            try fileManager.moveItem(at: file, to: target)
        }
        cacheReady = Self.imageFiles.allSatisfy { isUsable(imageFolder.appendingPathComponent($0), name: $0) }
        cacheStatus = cacheReady ? "DDI cache ready" : "DDI cache is incomplete or corrupted — Apply position repairs it"
        if !cacheReady {
            throw BridgeError(message: "The downloaded developer disk image cache is incomplete or corrupted. Tap Apply position and try again.")
        }
    }
}
