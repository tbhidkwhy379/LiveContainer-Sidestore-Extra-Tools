import SwiftUI
import UniformTypeIdentifiers

/// One configuration for the whole host: one pairing file, one WireGuard
/// profile, shared by the built-in SideStore and the SideInstaller module.
///
/// Inside LiveContainer, SideInstaller already reads the pairing file and the
/// certificate the built-in SideStore keeps (see `CompositePairingFile` and
/// `LiveContainerCertificate`). This type does not move that file. It only
/// reports where the shared copy is, so the Tools and Settings pages can show
/// it and so the user is never asked to set it up twice.
enum SIDSharedConfig {
    /// File names the pairing file has used across LiveContainer, SideStore and
    /// SideInstaller builds.
    private static let pairingFileNames = [
        "rp_pairing_file.plist",
        "combined_pairing_file.plist",
        "pairingFile.plist",
    ]

    /// The shared pairing file: the first known pairing file found in the
    /// app's own Documents tree.
    static var pairingFileURL: URL? {
        let documents = FileManager.default.urls(for: .documentDirectory,
                                                 in: .userDomainMask)[0]
        for name in pairingFileNames {
            let direct = documents.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
        }
        guard let walker = FileManager.default.enumerator(at: documents,
                                                          includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else {
            return nil
        }
        for case let url as URL in walker where pairingFileNames.contains(url.lastPathComponent) {
            return url
        }
        return nil
    }

    static var pairingFileExists: Bool { pairingFileURL != nil }

    /// The WireGuard profile shipped in the host bundle.
    static var loopbackConfURL: URL? {
        Bundle.main.url(forResource: "Loopback", withExtension: "conf")
    }

    /// Writes the bundled profile to a temporary file with a `.conf` name that
    /// WireGuard accepts, so the share sheet can hand it over.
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
        return destination
    }
}

/// The exported file, wrapped so `.sheet(item:)` can present it.
struct SIDExportedProfile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Settings › Tunnel gets this section: one tap to send `Loopback.conf` to
/// WireGuard, plus the two checks that matter before a refresh.
struct SIDLoopbackExportSection: View {
    @State private var exported: SIDExportedProfile?
    @State private var failure: String?

    var body: some View {
        Section {
            Button {
                do {
                    exported = SIDExportedProfile(url: try SIDSharedConfig.exportLoopbackConf())
                } catch {
                    failure = error.localizedDescription
                }
            } label: {
                Label("Export Loopback.conf to WireGuard", systemImage: "square.and.arrow.up")
            }

            LabeledContent("WireGuard tunnel",
                           value: exported == nil ? "Not exported yet" : "Ready to import")

            LabeledContent("Shared pairing file",
                           value: SIDSharedConfig.pairingFileExists ? "Found" : "Missing")
        } header: {
            Text("EMProxy (WireGuard)")
        } footer: {
            Text("""
            Turn on SideStore's EMProxy (WireGuard) Server, then open the \
            WireGuard app from the App Store and import the exported \
            Loopback.conf. Keep the tunnel on while you refresh apps and while \
            you pair.
            """)
        }
        .sheet(item: $exported) { item in
            SIDShareSheet(items: [item.url])
        }
        .alert("Could not export Loopback.conf",
               isPresented: Binding(get: { failure != nil },
                                    set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }
}

/// A share sheet, so the profile reaches the WireGuard app.
struct SIDShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
