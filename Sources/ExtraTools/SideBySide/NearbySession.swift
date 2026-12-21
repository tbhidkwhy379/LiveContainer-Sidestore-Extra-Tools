//
//  NearbySession.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Finds other iPhones on the same Wi-Fi network, or on a peer-to-peer Wi-Fi
//  link, that also run this host. A nearby device is shown only when its
//  Bonjour service `_sideloadhost._tcp` answers.
//

import Foundation
import Network
import UIKit

struct NearbyPeer: Identifiable, Equatable {
    let id: String
    let name: String
    let endpoint: NWEndpoint

    /// `.local` host name for the device. The receiver answers Bonjour, so the
    /// same name works for an HTTP request.
    var localHostName: String {
        let cleaned = name
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
        return "\(cleaned).local"
    }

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

    /// Bonjour service type that this host publishes and browses.
    static let serviceType = "_sideloadhost._tcp"

    @Published private(set) var state: State = .idle
    @Published private(set) var peers: [NearbyPeer] = []
    @Published private(set) var connectedPeer: NearbyPeer?
    @Published private(set) var connectionText = "No nearby device connected"

    private let queue = DispatchQueue(label: "ExtraTools.NearbySession")
    private var browser: NWBrowser?
    private var listener: NWListener?
    private var connection: NWConnection?

    func start() {
        stop()
        state = .searching
        peers = []
        connectedPeer = nil
        connectionText = "Looking for nearby devices…"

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
        if state.isSearching { state = .idle }
    }

    func connect(to peer: NearbyPeer) {
        connection?.cancel()
        connectedPeer = nil
        connectionText = "Connecting to \(peer.name)…"

        let connection = NWConnection(to: peer.endpoint, using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] connectionState in
            Task { @MainActor in
                guard let self else { return }
                switch connectionState {
                case .ready:
                    self.connectedPeer = peer
                    self.connectionText = "Connected to \(peer.name)"
                case .failed(let error):
                    self.connectedPeer = nil
                    self.connectionText = "Could not reach \(peer.name). \(error.localizedDescription)"
                case .waiting(let error):
                    self.connectedPeer = nil
                    self.connectionText = "Waiting for \(peer.name). \(error.localizedDescription)"
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
        connectedPeer = nil
        connectionText = "No nearby device connected"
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
            found.append(NearbyPeer(id: name, name: name, endpoint: result.endpoint))
        }
        peers = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if connectedPeer == nil {
            connectionText = peers.isEmpty
                ? "No nearby device found yet"
                : "\(peers.count) nearby device\(peers.count == 1 ? "" : "s") found"
        }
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
