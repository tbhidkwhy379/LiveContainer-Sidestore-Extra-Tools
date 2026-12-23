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

    private static let imageBase = "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/"

    private var imageFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExtraTools/DDI", isDirectory: true)
    }

    func apply(_ location: SimulatedLocation) async throws {
        guard let pairing = PairingStore.shared.url(for: .remoteRP) else {
            throw BridgeError(message: "No remote pairing file yet. Open Pairing first.")
        }
        isBusy = true
        defer { isBusy = false }
        try await downloadImage()
        _ = try await Bridge.run([
            "op": "location_set",
            "host": Bridge.thisDevice,
            "pairing_path": pairing.path,
            "ddi_dir": imageFolder.path,
            "latitude": location.latitude,
            "longitude": location.longitude,
        ])
        applied = location.text
    }

    func clear() async throws {
        isBusy = true
        defer { isBusy = false }
        applied = nil
        _ = try await Bridge.run(["op": "location_clear"])
    }

    /// Apple's developer disk image, needed once for developer services.
    private func downloadImage() async throws {
        try FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        for name in ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache"] {
            let target = imageFolder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            let (file, response) = try await URLSession.shared.download(from: URL(string: Self.imageBase + name)!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw BridgeError(message: "Could not download the developer disk image (\(name)).")
            }
            try FileManager.default.moveItem(at: file, to: target)
        }
    }
}
