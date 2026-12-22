//
//  OnDevicePairing.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//

import Foundation

/// Result of an on-device self-pairing run.
struct OnDevicePairingResult {
    let data: Data
    let kind: PairingFileKind
}

/// Abstraction over the platform's self-pairing capability.
///
/// The real implementation needs a private pairing entitlement and, on iOS 27+,
/// the Remote Pairing host APIs. Those are not available in an unsigned CI
/// build, so the default factory returns `OnDevicePairingStub`.
protocol OnDevicePairingGenerating {
    func generatePairingFile() async throws -> OnDevicePairingResult
}

/// Stub used in unsigned builds. It fails with a clear message instead of
/// pretending to succeed.
final class OnDevicePairingStub: OnDevicePairingGenerating {
    func generatePairingFile() async throws -> OnDevicePairingResult {
        throw OnDevicePairingError.unavailable(
            "On-device self-pairing needs a private pairing entitlement and the " +
            "iOS 27 Remote Pairing host APIs, which are not available in this " +
            "unsigned build. Import a pairing file instead."
        )
    }
}

enum OnDevicePairingError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        }
    }
}

/// Factory. Override by defining `EXTRATOOLS_NATIVE_PAIRING` and providing a
/// concrete `OnDevicePairingNative` type in a separate file.
enum OnDevicePairing {
    static func makeGenerator() -> OnDevicePairingGenerating {
        #if EXTRATOOLS_NATIVE_PAIRING
        return OnDevicePairingNative()
        #else
        return OnDevicePairingStub()
        #endif
    }
}
