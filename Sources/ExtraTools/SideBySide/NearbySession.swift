//
//  NearbySession.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Finds another iPhone on the same Wi-Fi network. Two paths:
//    1. Bonjour: the other host publishes `_sideloadhost._tcp`, so it is found
//       by name and no IP is typed.
//    2. Manual IP: the user types the address from Settings › Wi-Fi.
//  The transfer port is found by a short TCP probe of the receiver's known
//  ports, or set by hand. No port is assumed to be open.
//

import Foundation
import Network
import UIKit

struct NearbyPeer: Identifiable, Equatable {
    let id: String
    let name: String
    let host: String
    let port: UInt16

    static func == (lhs: NearbyPeer, rhs: NearbyPeer) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor
final class NearbySession: ObservableObject {
    enum State: Equatable {
        case idle
        case searching
        case failed(String)

        var isSearching: Bool {
            if case .searching = self { return true }
            return false
        }
    }

    enum Reachability: Equatable {
        case unknown
        case checking(String)
        case reachable(String)
        case unreachable(String)
    }

    /// Bonjour service type that this host publishes and browses.
    static let serviceType = "_sideloadhost._tcp"

    /// Ports the receiver may listen on. The first open port wins.
    static let candidatePorts: [UInt16] = [8987, 8988, 8989, 8990, 8991]

    @Published private(set) var state: State = .idle
    @Published private(set) var peers: [NearbyPeer] = []
    @Published private(set) var connectedPeer: NearbyPeer?
    @Published private(set) var connectionText = "No nearby device connected"
    @Published private(set) var reachability: Reachability = .unknown
    @Published private(set) var isScanning = false

    private let queue = DispatchQueue(label: "ExtraTools.NearbySession")
    private var browser: NWBrowser?
    private var listener: NWListener?
    private var connection: NWConnection?
    private var probeConnection: NWConnection?

    // MARK: - Discovery

    func start() {
        stop()
        state = .searching
        peers = []
        connectedPeer = nil
        reachability = .unknown
        connectionText = "Looking for another iPhone on this Wi-Fi network…"

        startListener()
        startBrowser()
    }

    func stop() {
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
        probeConnection?.cancel()
        probeConnection = nil
        if state.isSearching { state = .idle }
    }

    // MARK: - Connect

    func connect(to peer: NearbyPeer) {
        guard peer.port != 0 else {
            isScanning = true
            reachability = .checking("Looking for an open transfer port on \(peer.host)…")
            connectionText = "Checking ports on \(peer.name)…"
            findOpenPort(host: peer.host, ports: Self.candidatePorts) { [weak self] found in
                guard let self else { return }
                self.isScanning = false
                guard let found else {
                    self.reachability = .unreachable(
                        "\(peer.name) was found, but no transfer port answered. Type the IP and port by hand."
                    )
                    self.connectionText = "\(peer.name) does not answer on the transfer ports"
                    return
                }
                self.connect(to: NearbyPeer(id: peer.id, name: peer.name, host: peer.host, port: found))
            }
            return
        }

        connection?.cancel()
        connectedPeer = nil
        reachability = .checking("Checking \(peer.host):\(peer.port)…")
        connectionText = "Connecting to \(peer.name)…"

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(peer.host),
            port: NWEndpoint.Port(rawValue: peer.port) ?? 8987
        )
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] connectionState in
            Task { @MainActor in
                guard let self else { return }
                switch connectionState {
                case .ready:
                    self.connectedPeer = peer
                    self.reachability = .reachable("\(peer.host):\(peer.port) answers")
                    self.connectionText = "Connected to \(peer.name) on port \(peer.port)"
                case .failed(let error):
                    self.connectedPeer = nil
                    self.reachability = .unreachable(error.localizedDescription)
                    self.connectionText = "Could not reach \(peer.name). \(error.localizedDescription)"
                case .waiting(let error):
                    self.connectedPeer = nil
                    self.reachability = .unreachable(error.localizedDescription)
                    self.connectionText = "Waiting for \(peer.name). \(error.localizedDescription)"
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
    }

    /// Connects by IP address. When `port` is nil, the known receiver ports are
    /// probed and the first open one is used.
    func connectManually(host rawHost: String, port: UInt16?) {
        let host = rawHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
        guard !host.isEmpty else {
            reachability = .unreachable("Type the IP address shown in Settings › Wi-Fi on the other iPhone.")
            return
        }

        if let port {
            connect(to: NearbyPeer(id: "manual-\(host):\(port)", name: host, host: host, port: port))
            return
        }

        isScanning = true
        reachability = .checking("Looking for an open transfer port on \(host)…")
        findOpenPort(host: host, ports: Self.candidatePorts) { [weak self] found in
            guard let self else { return }
            self.isScanning = false
            guard let found else {
                self.reachability = .unreachable(
                    "No open port on \(host). Type the port by hand if the receiver uses a different one."
                )
                return
            }
            self.connect(to: NearbyPeer(id: "manual-\(host):\(found)", name: host, host: host, port: found))
        }
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
        connectedPeer = nil
        reachability = .unknown
        connectionText = "No nearby device connected"
    }

    // MARK: - Port probe

    /// One TCP connect per candidate port, in order, each with a short timeout.
    /// The first port that answers wins. No retry loop.
    private func findOpenPort(host: String, ports: [UInt16], completion: @escaping (UInt16?) -> Void) {
        var remaining = ports

        func tryNext() {
            guard let port = remaining.first else {
                completion(nil)
                return
            }
            remaining.removeFirst()

            var finished = false
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port) ?? 8987,
                using: .tcp
            )
            self.probeConnection = connection

            let finish: (UInt16?) -> Void = { result in
                guard !finished else { return }
                finished = true
                connection.cancel()
                Task { @MainActor in
                    if result == nil { tryNext() } else { completion(result) }
                }
            }

            connection.stateUpdateHandler = { connectionState in
                switch connectionState {
                case .ready:
                    finish(port)
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.0) { finish(nil) }
        }

        tryNext()
    }

    // MARK: - Browser

    private func startBrowser() {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true

        let browser = NWBrowser(
            for: .bonjour(type: Self.serviceType, domain: nil),
            using: parameters
        )
        self.browser = browser

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.apply(results: results)
            }
        }
        browser.stateUpdateHandler = { [weak self] browserState in
            Task { @MainActor in
                guard let self else { return }
                if case .failed(let error) = browserState, self.state.isSearching {
                    self.state = .failed("Local network search stopped. \(error.localizedDescription)")
                }
            }
        }
        browser.start(queue: queue)
    }

    private func apply(results: Set<NWBrowser.Result>) {
        var found: [NearbyPeer] = []
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            let host = Self.localHostName(from: name)
            // The port is found when the user connects, not assumed here.
            found.append(NearbyPeer(id: name, name: name, host: host, port: 0))
        }
        peers = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if connectedPeer == nil {
            connectionText = peers.isEmpty
                ? "No other iPhone found yet"
                : "\(peers.count) other iPhone\(peers.count == 1 ? "" : "s") found"
        }
    }

    /// `My iPhone` becomes `My-iPhone.local`, which resolves with Bonjour.
    static func localHostName(from serviceName: String) -> String {
        let cleaned = serviceName
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
        return "\(cleaned).local"
    }

    // MARK: - Advertise

    private func startListener() {
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true

            let listener = try NWListener(using: parameters, on: .any)
            listener.service = NWListener.Service(
                name: UIDevice.current.name,
                type: Self.serviceType
            )
            listener.newConnectionHandler = { connection in
                // This host advertises itself. It does not accept installs.
                connection.cancel()
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            state = .failed("This device could not advertise itself. \(error.localizedDescription)")
        }
    }
}
