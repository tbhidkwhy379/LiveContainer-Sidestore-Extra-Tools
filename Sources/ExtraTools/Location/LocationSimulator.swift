//
//  LocationSimulator.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Sends and clears a simulated position over the loopback tunnel. The tunnel
//  helper takes a small JSON request, so the same call works when the helper is
//  started by hand or by the host. Every call is one request with a timeout:
//  no polling and no retry loop.
//

import Foundation

@MainActor
final class LocationSimulator: ObservableObject {
    enum State: Equatable {
        case idle
        case applying
        case applied
        case cleared
        case failed(String)

        var isBusy: Bool { self == .applying }

        var text: String {
            switch self {
            case .idle: return "No position sent yet."
            case .applying: return "Sending the position…"
            case .applied: return "The device now reports the simulated position."
            case .cleared: return "The device reports its real position again."
            case .failed(let reason): return reason
            }
        }
    }

    static let defaultEndpoint = "127.0.0.1:51820"

    @Published private(set) var state: State = .idle

    func apply(_ location: SimulatedLocation, endpoint: String = LocationSimulator.defaultEndpoint) {
        send(endpoint: endpoint, body: [
            "latitude": location.latitude,
            "longitude": location.longitude,
            "clear": false,
        ])
    }

    func clear(endpoint: String = LocationSimulator.defaultEndpoint) {
        send(endpoint: endpoint, body: [
            "clear": true,
        ])
    }

    func reset() {
        state = .idle
    }

    // MARK: - Request

    private func send(endpoint: String, body: [String: Any]) {
        guard !state.isBusy else { return }

        guard let url = URL(string: "http://\(endpoint)/location") else {
            state = .failed("The tunnel address is not valid.")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 8
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        state = .applying

        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            let message = error?.localizedDescription

            Task { @MainActor in
                guard let self else { return }

                if let message {
                    self.state = .failed("No tunnel helper answered on \(endpoint). Start the loopback helper and try again. \(message)")
                    return
                }

                guard let status else {
                    self.state = .failed("The tunnel helper did not answer.")
                    return
                }

                guard (200..<300).contains(status) else {
                    self.state = .failed("The tunnel helper answered with \(status).")
                    return
                }

                let isClear = (body["clear"] as? Bool) == true
                self.state = isClear ? .cleared : .applied
            }
        }
        .resume()
    }
}
