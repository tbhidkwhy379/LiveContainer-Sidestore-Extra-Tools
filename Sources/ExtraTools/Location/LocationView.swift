//
//  LocationView.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Interactive location spoofing: pick a point on the map, drag the pin, type
//  coordinates, or use a preset. The chosen position stays in step with the
//  map and can be sent to the device over the loopback tunnel, shared as GPX,
//  or cleared so the device reports its real position again.
//

import SwiftUI
import MapKit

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
    @StateObject private var simulator = LocationSimulator()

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
    @State private var endpoint = LocationSimulator.defaultEndpoint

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

                mapCard
                inputCard
                presetsCard
                actionsCard
                statusCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(ExtraToolsTheme.page.ignoresSafeArea())
        .navigationTitle("Location")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadSaved() }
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
                     : "Tap or long-press the map to move the pin. Drag to move the map.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func mapView(proxy: MapProxy) -> some View {
        let map = Map(position: $camera) {
            Annotation("Simulated", coordinate: pin) {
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

                HStack(spacing: 10) {
                    Text("Helper")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("127.0.0.1:51820", text: $endpoint)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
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
                    title: "Apply simulated location",
                    systemImage: "location.fill",
                    tint: .green,
                    isEnabled: location != nil && !simulator.state.isBusy
                ) {
                    if let location { simulator.apply(location, endpoint: endpoint) }
                }

                ExtraToolsPrimaryButton(
                    title: "Reset to Real Location",
                    systemImage: "location.slash",
                    tint: .orange,
                    isEnabled: !simulator.state.isBusy
                ) {
                    simulator.clear(endpoint: endpoint)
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

    private var statusCard: some View {
        ExtraToolsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Device state", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))

                Text(simulator.state.text)
                    .font(.footnote)
                    .foregroundStyle(simulatorColor)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Applying a position needs the loopback helper on the tunnel. Without the helper, the device keeps its real position.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

    private var simulatorColor: Color {
        switch simulator.state {
        case .applied, .cleared: return ExtraToolsTheme.success
        case .failed: return ExtraToolsTheme.warning
        default: return .secondary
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
