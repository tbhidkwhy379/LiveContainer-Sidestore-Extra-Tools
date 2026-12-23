//
//  LocationView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Pick a position on the map, drag the pin, type coordinates, or use a
//  preset. The chosen position can be saved, copied, or shared as a GPX file.
//
//  Changing the position the device reports needs the device's developer
//  services. This build does not link them, so the page says what is needed
//  instead of pretending to send a request.
//

import SwiftUI
import MapKit
import UIKit

struct SimulatedLocation: Equatable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool {
        latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180
    }

    var text: String {
        String(format: "%.5f, %.5f", latitude, longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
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
    @State private var latitude = "37.3349"
    @State private var longitude = "-122.0090"
    @State private var pin = CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)
    @State private var camera: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090),
            span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        )
    )
    @State private var dragMovesPin = true

    @State private var exported: ExtraToolsExportedProfile?
    @State private var message: String?
    @State private var savedText: String?
    @State private var didLoadSaved = false
    @ObservedObject private var bridge = LocationBridge.shared
    @StateObject private var probe = LoopbackProbe()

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

                mapCard
                inputCard
                presetsCard
                actionsCard
                applyCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Location")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            bridge.refreshCacheState()
            // onAppear also fires on tab switches; do not overwrite edits.
            guard !didLoadSaved else { return }
            didLoadSaved = true
            loadSaved()
        }
        .onChange(of: latitude) { _, _ in syncPinFromFields() }
        .onChange(of: longitude) { _, _ in syncPinFromFields() }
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

    // MARK: - Map

    private var mapCard: some View {
        ExtraToolsCard(padding: 12) {
            VStack(spacing: 10) {
                MapReader { proxy in
                    mapView(proxy: proxy)
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Picker("Drag behaviour", selection: $dragMovesPin) {
                    Text("Drag pin").tag(true)
                    Text("Move map").tag(false)
                }
                .pickerStyle(.segmented)

                Text(dragMovesPin
                     ? "Drag anywhere on the map to move the pin. Tap to jump."
                     : "Tap the map to move the pin. Drag to move the map.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func mapView(proxy: MapProxy) -> some View {
        let map = Map(position: $camera) {
            Annotation("Selected", coordinate: pin) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)
                    .shadow(radius: 2)
            }
        }
        .mapStyle(.standard)

        if dragMovesPin {
            map.highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if let coordinate = proxy.convert(value.location, from: .local) {
                            setPin(coordinate, recenter: false)
                        }
                    }
            )
        } else {
            map.gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        if let coordinate = proxy.convert(value.location, from: .local) {
                            setPin(coordinate, recenter: false)
                        }
                    }
            )
        }
    }

    // MARK: - Input

    private var inputCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Coordinates")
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
                            setPin(preset.location.coordinate, recenter: true)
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
                ExtraToolsPrimaryButton(
                    title: "Copy coordinates",
                    systemImage: "doc.on.doc",
                    tint: .blue,
                    isEnabled: location != nil
                ) {
                    if let location {
                        UIPasteboard.general.string = location.text
                        message = "Copied \(location.text)."
                    }
                }

                ExtraToolsPrimaryButton(title: "Save position", systemImage: "mappin.and.ellipse", tint: .teal, isEnabled: location != nil) {
                    save()
                }

                ExtraToolsPrimaryButton(title: "Share as GPX", systemImage: "square.and.arrow.up", tint: .indigo, isEnabled: location != nil) {
                    export()
                }
            }
        }
    }

    private var applyCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Apply to the device")
                    .font(ExtraToolsTheme.titleFont())

                ExtraToolsValueRow(
                    title: "Developer bridge",
                    value: Bridge.isAvailable ? (bridge.applied.map { "Set to \($0)" } ?? "Ready") : "Not in this build",
                    valueColor: Bridge.isAvailable ? ExtraToolsTheme.success : ExtraToolsTheme.warning
                )
                ExtraToolsValueRow(title: "Tunnel", value: tunnelText)
                ExtraToolsValueRow(
                    title: "DDI cache",
                    value: bridge.cacheStatus,
                    valueColor: bridge.cacheReady ? ExtraToolsTheme.success : ExtraToolsTheme.warning
                )

                Button("Check tunnel") { probe.check() }
                    .font(.subheadline)

                ExtraToolsPrimaryButton(
                    title: bridge.isBusy ? "Working…" : "Apply position",
                    systemImage: "location.fill",
                    tint: .green,
                    isEnabled: Bridge.isAvailable && location != nil && !bridge.isBusy
                ) {
                    guard let location else { return }
                    Task {
                        do { try await bridge.apply(location) } catch { message = error.localizedDescription }
                    }
                }

                ExtraToolsPrimaryButton(title: "Clear simulated position", systemImage: "location.slash", tint: .gray, isEnabled: Bridge.isAvailable && !bridge.isBusy) {
                    Task {
                        do { try await bridge.clear() } catch { message = error.localizedDescription }
                    }
                }

                Divider()

                Text("DDI cache recovery")
                    .font(.subheadline.weight(.semibold))

                ExtraToolsPrimaryButton(
                    title: "Clear / Re-download DDI cache",
                    systemImage: "arrow.down.circle",
                    tint: .teal,
                    isEnabled: Bridge.isAvailable && !bridge.isBusy
                ) {
                    Task {
                        do { try await bridge.redownloadDDICache() } catch { message = error.localizedDescription }
                    }
                }

                ExtraToolsPrimaryButton(
                    title: "Clear DDI cache only",
                    systemImage: "trash",
                    tint: .orange,
                    isEnabled: Bridge.isAvailable && !bridge.isBusy
                ) {
                    bridge.clearDDICache()
                }

                Text("Needs Developer Mode, an unlocked iPhone, the saved pairing file and the loopback tunnel. The first use downloads Apple's developer disk image (personalized DDI). If mounting fails with ImageMountFailed or the device returns another code, keep the iPhone unlocked, check Settings → Privacy & Security → Developer Mode, then tap Clear / Re-download DDI cache to replace a corrupted or mismatched cache. Extra Tools checks for an already-mounted personalized DDI before mounting again. The position lasts while Extra Tools stays open; if iOS closes it, the real position returns.")
                    .font(.caption)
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

    // MARK: - Helpers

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

    private func setPin(_ coordinate: CLLocationCoordinate2D, recenter: Bool) {
        pin = coordinate

        let lat = String(format: "%.5f", coordinate.latitude)
        let lon = String(format: "%.5f", coordinate.longitude)
        if latitude != lat { latitude = lat }
        if longitude != lon { longitude = lon }

        if recenter {
            withAnimation(.easeInOut(duration: 0.25)) {
                camera = .region(
                    MKCoordinateRegion(center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05))
                )
            }
        }
    }

    private func syncPinFromFields() {
        guard let location else { return }
        pin = location.coordinate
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
        let saved = SimulatedLocation(latitude: lat, longitude: lon)
        setPin(saved.coordinate, recenter: true)
        savedText = saved.text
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
