//
//  AppleSessionKeychain.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Token-only account storage. The Apple ID password is never written here.
//  The developer session token is encrypted at rest by the iOS Keychain and is
//  bound to this device (AfterFirstUnlockThisDeviceOnly, never synchronised).
//

import Foundation
import Security

struct SavedAppleSession: Codable, Equatable {
    let email: String
    let teamID: String
    let teamName: String
    let isFree: Bool
    let adsid: String
    let token: String
    let duration: UInt64
    let expiry: UInt64
}

enum AppleSessionKeychain {
    private static let service = "com.kdt.livecontainer.extratools.apple-session"
    private static let account = "mine"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> SavedAppleSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let saved = try? JSONDecoder().decode(SavedAppleSession.self, from: data)
        else {
            return nil
        }
        return saved
    }

    static func save(_ session: SavedAppleSession) throws {
        let data = try JSONEncoder().encode(session)
        let update = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if update == errSecSuccess { return }
        if update != errSecItemNotFound {
            throw BridgeError(message: "The iOS Keychain could not update the saved account (error \(update)).")
        }
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let add = SecItemAdd(query as CFDictionary, nil)
        guard add == errSecSuccess else {
            throw BridgeError(message: "The iOS Keychain could not save the account token (error \(add)).")
        }
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
