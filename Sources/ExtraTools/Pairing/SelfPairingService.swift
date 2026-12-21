//
//  SelfPairingService.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  On-device self-pairing. The host keeps a loopback muxer for the built-in
//  SideStore. This service speaks to lockdownd on that loopback path, asks for
//  a fresh pair record, validates the answer, and writes it into SideStore's
//  Documents folder. No computer is needed after the first sideload.
//
//  The request is one plain property list over TCP, then one reply. There is no
//  polling and no retry loop. If the muxer does not answer, the page says so.
//

import Foundation
import Network

@MainActor
final class SelfPairingService: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting
        case pairing
        case saving
        case done
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .connecting, .pairing, .saving: return true
            default: return false
            }
        }
    }

    static let defaultPort: UInt16 = 62078

    @Published private(set) var state: State = .idle
    @Published private(set) var detail = ""

    private let store = PairingStore.shared
    private let queue = DispatchQueue(label: "ExtraTools.SelfPairing")

    private var connection: NWConnection?
    private var received = Data()
    private var timeout: DispatchWorkItem?
    private var isFinished = false

    // MARK: - Public

    func generate(port: UInt16 = SelfPairingService.defaultPort) {
        guard !state.isBusy else { return }
        teardown()
        isFinished = false

        state = .connecting
        detail = "Opening the loopback tunnel on port \(port)…"

        let endpoint = NWEndpoint.hostPort(
            host: "127.0.0.1",
            port: NWEndpoint.Port(rawValue: port) ?? 62078
        )
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self] connectionState in
            Task { @MainActor in
                guard let self else { return }
                switch connectionState {
                case .ready:
                    self.sendPairRequest()
                case .failed(let error):
                    self.fail("The on-device tunnel did not answer. Start the built-in SideStore and keep the tunnel on. \(error.localizedDescription)")
                case .waiting(let error):
                    self.fail("The on-device tunnel is not reachable on port \(port). \(error.localizedDescription)")
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
        scheduleTimeout()
    }

    func cancel() {
        teardown()
        state = .idle
        detail = ""
    }

    // MARK: - Request

    private func sendPairRequest() {
        state = .pairing
        detail = "Asking the device for a new pairing record…"

        let hostID = Self.persistentIdentifier(forKey: "ExtraToolsPairingHostID")
        let systemBUID = Self.persistentIdentifier(forKey: "ExtraToolsPairingSystemBUID")

        let request: [String: Any] = [
            "MessageType": "Pair",
            "HostID": hostID,
            "SystemBUID": systemBUID,
            "Verbose": true,
            "PairRecord": [
                "HostID": hostID,
                "SystemBUID": systemBUID,
            ],
        ]

        guard let payload = try? PropertyListSerialization.data(
            fromPropertyList: request,
            format: .xml,
            options: 0
        ) else {
            fail("The pairing request could not be built.")
            return
        }

        connection?.send(content: payload, completion: .contentProcessed { [weak self] error in
            Task { @MainActor in
                guard let self, !self.isFinished else { return }
                if let error {
                    self.fail("The pairing request could not be sent. \(error.localizedDescription)")
                    return
                }
                self.receive()
            }
        })
    }

    // MARK: - Reply

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, !self.isFinished else { return }

                if let data, !data.isEmpty {
                    self.received.append(data)
                }
                if let error {
                    self.fail("The pairing reply stopped early. \(error.localizedDescription)")
                    return
                }
                if self.consumeIfReady() { return }
                if isComplete {
                    self.fail("The device closed the pairing connection without a record.")
                    return
                }
                self.receive()
            }
        }
    }

    /// Returns true when the reply was complete and handled.
    private func consumeIfReady() -> Bool {
        guard received.range(of: Data("</plist>".utf8)) != nil else { return false }

        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let plist = try? PropertyListSerialization.propertyList(from: received, options: [], format: &format),
              let dictionary = plist as? [String: Any]
        else {
            fail("The device sent an answer that is not a pairing record.")
            return true
        }

        if let errorText = dictionary["Error"] as? String {
            let reason = dictionary["ErrorDescription"] as? String
            fail("The device refused to pair: \(errorText)\(reason.map { " — \($0)" } ?? "")")
            return true
        }

        guard let record = pairingRecord(from: dictionary) else {
            fail("The device answered, but the record has no certificate. Pair once over USB, then try again.")
            return true
        }

        save(record)
        return true
    }

    /// Returns the record only if it is a complete lockdown pairing record.
    private func pairingRecord(from dictionary: [String: Any]) -> [String: Any]? {
        var record = dictionary
        record.removeValue(forKey: "MessageType")
        record.removeValue(forKey: "Verbose")

        guard record["DeviceCertificate"] != nil, record["HostCertificate"] != nil else {
            return nil
        }
        if record["DevicePublicKey"] == nil, record["RootCertificate"] == nil {
            return nil
        }
        return record
    }

    private func save(_ record: [String: Any]) {
        state = .saving
        detail = "Writing the pairing file into SideStore's Documents folder…"

        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: record,
            format: .xml,
            options: 0
        ) else {
            fail("The pairing record could not be written.")
            return
        }

        do {
            let info = try store.install(data, kind: .lockdown)
            finish(with: "Saved \(info.kind.fileName). SideStore and Extra Tools now use the same file.")
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            fail(reason)
        }
    }

    // MARK: - End states

    private func finish(with message: String) {
        guard !isFinished else { return }
        isFinished = true
        timeout?.cancel()
        connection?.cancel()
        connection = nil
        state = .done
        detail = message
    }

    private func fail(_ message: String) {
        guard !isFinished else { return }
        isFinished = true
        timeout?.cancel()
        connection?.cancel()
        connection = nil
        state = .failed(message)
        detail = message
    }

    private func teardown() {
        isFinished = true
        timeout?.cancel()
        timeout = nil
        connection?.cancel()
        connection = nil
        received.removeAll()
    }

    private func scheduleTimeout() {
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.fail("The device did not answer in time. Keep the tunnel on and try again.")
            }
        }
        timeout = work
        // One shot. No loop and no retry.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    private static func persistentIdentifier(forKey key: String) -> String {
        if let existing = UserDefaults.standard.string(forKey: key) {
            return existing
        }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }
}
