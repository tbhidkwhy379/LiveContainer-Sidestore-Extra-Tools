//
//  ReceiverlessPairing.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import Foundation
import Network

/// Abstraction over the receiverless Side by Side pairing engine.
///
/// The real implementation talks to lockdownd (port 62078), runs Remote
/// Pairing (`pairPeer`) on iOS 27+, and writes the pairing record into the
/// target app's container via `house_arrest_vend_container`. Those are
/// private/C-level APIs that are not available in an unsigned CI build, so
/// the default factory returns `ReceiverlessPairingStub`.
protocol ReceiverlessPairingEngine {
    /// Whether the target's IP address is known.
    var knowsAddress: Bool { get set }

    /// Probe port 62078 on the target with a fast timeout. Returns true if it
    /// answers.
    func probeLockdownPort(host: String) async -> Bool

    /// Lockdown Pair with a fresh HostID. Calls `onTrustPrompt` once
    /// lockdownd answers, so the UI can show the Trust card.
    func lockdownPair(host: String, hostID: String) async throws -> Data

    /// Remote Pairing from the target's Settings (iOS 27+). Returns the IP the
    /// target connected from and the path to the generated RPPairing file.
    func remotePair(identifier: String, pinHandler: @escaping (String) -> Void) async throws -> (address: String, recordPath: String)

    /// Write the pairing record into the target app's container.
    func handOff(record: Data, bundleID: String, relativePath: String) async throws
}

final class ReceiverlessPairingStub: ReceiverlessPairingEngine {
    var knowsAddress: Bool = false

    func probeLockdownPort(host: String) async -> Bool { false }

    func lockdownPair(host: String, hostID: String) async throws -> Data {
        throw ReceiverlessPairingError.unavailable(
            "Receiverless pairing needs lockdownd access and a pairing " +
            "entitlement that are not available in this unsigned build."
        )
    }

    func remotePair(identifier: String, pinHandler: @escaping (String) -> Void) async throws -> (address: String, recordPath: String) {
        throw ReceiverlessPairingError.unavailable(
            "Remote Pairing from Settings needs the iOS 27 pairing host APIs " +
            "that are not available in this unsigned build."
        )
    }

    func handOff(record: Data, bundleID: String, relativePath: String) async throws {
        throw ReceiverlessPairingError.unavailable(
            "Writing into the target app container needs house_arrest, which " +
            "is not available in this unsigned build."
        )
    }
}

enum ReceiverlessPairingError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        }
    }
}

enum ReceiverlessPairing {
    static func makeEngine() -> ReceiverlessPairingEngine {
        #if EXTRATOOLS_NATIVE_PAIRING
        // Native implementation would live in a separate file gated by this flag.
        return ReceiverlessPairingStub()
        #else
        return ReceiverlessPairingStub()
        #endif
    }
}

/// Fast TCP probe of port 62078, used before a lockdown Pair attempt.
enum LockdownPortProbe {
    static let port: UInt16 = 62078

    static func probe(host: String, timeout: TimeInterval = 1.0) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: port)!,
                using: .tcp
            )
            var finished = false
            let finish: (Bool) -> Void = { result in
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }
}
