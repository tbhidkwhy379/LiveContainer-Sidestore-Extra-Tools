//
//  LoopbackProbe.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  A TCP connect test through the loopback tunnel. EMProxy itself listens on
//  UDP 127.0.0.1:51820 (WireGuard), which TCP cannot reach, so this connects to
//  lockdownd at the tunnel peer address, as SideStore does.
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

    /// Tunnel peer from `Loopback.conf` (`AllowedIPs`) and lockdownd's port.
    private static let peerHost = "10.7.0.1"
    private static let lockdowndPort: UInt16 = 62078

    @Published private(set) var state: State = .idle

    private var connection: NWConnection?

    func check() {
        connection?.cancel()
        state = .checking

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(Self.peerHost),
            port: NWEndpoint.Port(rawValue: Self.lockdowndPort)!
        )
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self, weak connection] connectionState in
            DispatchQueue.main.async { [weak self, weak connection] in
                // Ignore callbacks from an earlier check.
                guard let self, let connection, self.connection === connection else { return }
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection else { return }
            self.finish(.unreachable("No answer through the tunnel. Is it on?"))
        }
    }

    private func finish(_ result: State) {
        state = result
        connection?.cancel()
        connection = nil
    }
}
