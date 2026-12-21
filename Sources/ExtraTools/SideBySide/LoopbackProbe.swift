//
//  LoopbackProbe.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  A TCP connect test to SideStore's EMProxy server. It tells the user whether
//  the WireGuard tunnel is up before they start a second device or a refresh.
//

import Foundation
import Combine
import Network

@MainActor
final class LoopbackProbe: ObservableObject {
    enum State {
        case idle
        case checking
        case reachable
        case unreachable(String)
    }

    @Published private(set) var state: State = .idle

    private var connection: NWConnection?

    func check(host: String = "127.0.0.1", port: UInt16 = 51820) {
        connection?.cancel()
        connection = nil
        state = .checking

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 51820
        )
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self] connectionState in
            DispatchQueue.main.async {
                guard let self else { return }
                switch connectionState {
                case .ready:
                    self.finish(.reachable)
                case .failed(let error):
                    self.finish(.unreachable(error.localizedDescription))
                case .waiting(let error):
                    self.finish(.unreachable(error.localizedDescription))
                default:
                    break
                }
            }
        }
        connection.start(queue: .global(qos: .userInitiated))

        // One shot timeout. No polling and no retry loop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            if case .checking = self.state {
                self.finish(.unreachable("No answer on port \(port). Is the tunnel on?"))
            }
        }
    }

    private func finish(_ result: State) {
        state = result
        connection?.cancel()
        connection = nil
    }
}
