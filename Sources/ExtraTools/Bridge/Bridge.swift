//
//  Bridge.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Loads ExtraToolsBridge.dylib (built from bridge/ by CI) at runtime. A build
//  without it still works and says the feature is missing.
//

import Foundation

struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private typealias BridgeCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
private typealias BridgeCall = @convention(c) (UnsafePointer<CChar>?, BridgeCallback, UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>?
private typealias BridgeFree = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void

private final class EventRelay: @unchecked Sendable {
    let handler: @Sendable ([String: Any]) -> String
    init(_ handler: @escaping @Sendable ([String: Any]) -> String) { self.handler = handler }
}

private let relayCallback: BridgeCallback = { context, event in
    guard let context, let event else { return nil }
    let relay = Unmanaged<EventRelay>.fromOpaque(context).takeUnretainedValue()
    let data = Data(String(cString: event).utf8)
    let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    // Rust frees this with free().
    return strdup(relay.handler(object))
}

enum Bridge {
    /// The other end of the loopback tunnel, which is this iPhone itself.
    static let thisDevice = "10.7.0.1"

    private static let symbols: (call: BridgeCall, free: BridgeFree)? = {
        let path = Bundle.main.bundlePath + "/Frameworks/ExtraToolsBridge.dylib"
        guard let handle = dlopen(path, RTLD_NOW),
              let call = dlsym(handle, "et_call"),
              let free = dlsym(handle, "et_free")
        else { return nil }
        return (unsafeBitCast(call, to: BridgeCall.self), unsafeBitCast(free, to: BridgeFree.self))
    }()

    static var isAvailable: Bool { symbols != nil }

    /// Runs one operation on its own thread. Returns the `result` value.
    @MainActor
    static func run(
        _ request: [String: Any],
        onEvent: @escaping @Sendable ([String: Any]) -> String = { BridgePrompter.shared.handle($0) }
    ) async throws -> Any? {
        guard let symbols else {
            throw BridgeError(message: "This build does not contain ExtraToolsBridge.dylib.")
        }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        let relay = EventRelay(onEvent)

        let reply: Data = await withCheckedContinuation { continuation in
            let thread = Thread {
                let context = Unmanaged.passRetained(relay).toOpaque()
                defer { Unmanaged<EventRelay>.fromOpaque(context).release() }
                let pointer = json.withCString { symbols.call($0, relayCallback, context) }
                defer { symbols.free(pointer) }
                continuation.resume(returning: pointer.map { Data(String(cString: $0).utf8) } ?? Data())
            }
            thread.stackSize = 4 << 20
            thread.start()
        }

        guard let object = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
            throw BridgeError(message: "The bridge returned nothing.")
        }
        guard object["ok"] as? Bool == true else {
            throw BridgeError(message: object["error"] as? String ?? "Unknown bridge error.")
        }
        return object["result"]
    }
}
