//
//  LocationView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Location spoofing runs over the same loopback/RSD tunnel. This page keeps
//  the chosen position, checks the tunnel, and writes a GPX file the user can
//  hand to a device-side helper. Coordinates are not secret, so they may be
//  kept in UserDefaults.
//

import SwiftUI

struct SimulatedLocation: Equatable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool {
        latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180
    }

    var text: String {
        String(format: "%.5f, %.5f", latitude, longitude)
    }
}

struct LocationPreset: Identifiable {
    let name: String
    let location: SimulatedLocation
    var id: String { name }
}

enum LocationPresets {
    static let all: [LocationPreset] = [
        LocationPreset(name: "Cupertino", location: SimulatedLocation(latitude: 37.3349, longitude: -122.0090)),
        LocationPreset(name: "London", location: SimulatedLocation(latitude: 51.5074, longitude: -0.1278)),
        LocationPreset(name: "Tokyo", location: SimulatedLocation(latitude: 35.6762, longitude: 139.6503)),
        LocationPreset(name: "Sydney", location: SimulatedLocation(latitude: -33.8688, longitude: 151.2093)),
    ]
}

enum GPXExporter {
    static func write(_ location: SimulatedLocation, name: String = "Simulated Location") throws -> URL {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Extra Tools" xmlns="http://www.topografix.com/GPX/1/1">
          <wpt lat="\(location.latitude)" lon="\(location.longitude)">
            <name>\(name)</name>
          </wpt>
        </gpx>
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SimulatedLocation.gpx")
        try xml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

struct LocationView: View {
    @StateObject private var probe = LoopbackProbe()
    @State private var latitude = "37.3349"
    @State private var longitude = "-122.0090"
    @State private var exported: ExtraToolsExportedProfile?
    @State private var message: String?
    @State private var savedText: String?

    private var location: SimulatedLocation? {
        guard let lat = Double(latitude.replacingOccurrences(of: ",", with: ".")),
              let lon = Double(longitude.replacingOccurrences(of: ",", with: "."))
        else {
            return nil
        }
        let candidate = SimulatedLocation(latitude: lat, longitude: lon)
        return candidate.isValid ? candidate : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ExtraToolsToolHeader(tool: .location)

                inputCard
                presetsCard
                actionsCard
                explainerCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Location")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadSaved() }
        .sheet(item: $exported) { item in
            ExtraToolsShareSheet(items: [item.url])
        }
        .alert(
            "Location",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var inputCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Position")
                    .font(ExtraToolsTheme.titleFont())

                HStack(spacing: 12) {
                    coordinateField(title: "Latitude", text: $latitude)
                    coordinateField(title: "Longitude", text: $longitude)
                }

                HStack(spacing: 8) {
                    Image(systemName: location == nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(location == nil ? ExtraToolsTheme.warning : ExtraToolsTheme.success)
                    Text(location?.text ?? "Enter a latitude from -90 to 90 and a longitude from -180 to 180.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }

                if let savedText {
                    Text("Saved: \(savedText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var presetsCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Presets")
                    .font(ExtraToolsTheme.titleFont())

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(LocationPresets.all) { preset in
                        Button {
                            latitude = String(format: "%.5f", preset.location.latitude)
                            longitude = String(format: "%.5f", preset.location.longitude)
                        } label: {
                            Text(preset.name)
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var actionsCard: some View {
        ExtraToolsCard {
            VStack(spacing: 12) {
                ExtraToolsPrimaryButton(title: "Save position", systemImage: "mappin.and.ellipse", tint: .green, isEnabled: location != nil) {
                    save()
                }
                ExtraToolsPrimaryButton(title: "Share as GPX", systemImage: "square.and.arrow.up", tint: .teal, isEnabled: location != nil) {
                    export()
                }
                ExtraToolsPrimaryButton(title: "Check tunnel", systemImage: "antenna.radiowaves.left.and.right", tint: .orange) {
                    probe.check()
                }
            }
        }
    }

    private var explainerCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Tunnel state", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                Text(tunnelText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("""
                Applying a position needs a device-side helper on the tunnel. Export \
                the GPX file, keep the tunnel up, and load the file in that helper. \
                With no helper running, the position is only stored and shared.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func coordinateField(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .keyboardType(.numbersAndPunctuation)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
        }
    }

    private var tunnelText: String {
        switch probe.state {
        case .idle: return "Not checked yet. Tap Check tunnel."
        case .checking: return "Checking the tunnel…"
        case .reachable: return "The tunnel is up and EMProxy answers."
        case .unreachable(let reason): return "The tunnel is down. \(reason)"
        }
    }

    private func save() {
        guard let location else { return }
        UserDefaults.standard.set(location.latitude, forKey: "ExtraToolsLocationLatitude")
        UserDefaults.standard.set(location.longitude, forKey: "ExtraToolsLocationLongitude")
        savedText = location.text
    }

    private func loadSaved() {
        guard UserDefaults.standard.object(forKey: "ExtraToolsLocationLatitude") != nil else { return }
        let lat = UserDefaults.standard.double(forKey: "ExtraToolsLocationLatitude")
        let lon = UserDefaults.standard.double(forKey: "ExtraToolsLocationLongitude")
        latitude = String(format: "%.5f", lat)
        longitude = String(format: "%.5f", lon)
        savedText = SimulatedLocation(latitude: lat, longitude: lon).text
    }

    private func export() {
        guard let location else { return }
        do {
            exported = ExtraToolsExportedProfile(url: try GPXExporter.write(location))
        } catch {
            message = error.localizedDescription
        }
    }
}
