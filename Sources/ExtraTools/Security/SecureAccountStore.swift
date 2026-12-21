//
//  SecureAccountStore.swift
//  Extra Tools — part of Unified Sideload Host
//
//  Copyright (C) 2026 the Unified Sideload Host contributors.
//  Licensed under the GNU Affero General Public License v3.0. See LICENSE.
//
//  Apple Account material is written to the iOS Keychain only. Nothing goes
//  into a plain file or UserDefaults.
//
//  First choice: iCloud Keychain (`kSecAttrSynchronizable: true`). Free
//  sideloaded accounts often lose the keychain-access-group or iCloud
//  entitlement, and then the SecItem call fails with
//  `errSecMissingEntitlement` (-34018). In that case this store falls back to
//  the local encrypted keychain (`kSecAttrSynchronizable: false`) and reports
//  the fallback so Settings can show a note.
//

import Foundation
import Security

enum SecureAccountStoreMode: String {
    case iCloudKeychain
    case localKeychain

    var title: String {
        switch self {
        case .iCloudKeychain: return "iCloud Keychain"
        case .localKeychain: return "Local Keychain"
        }
    }
}

struct SecureAccountStoreStatus {
    let mode: SecureAccountStoreMode
    let reason: String?
}

enum SecureAccountStoreError: LocalizedError {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "Keychain error \(status): \(detail)"
        }
    }
}

/// Small wrapper over `SecItem` with the synchronizable-first policy.
final class SecureAccountStore {
    static let shared = SecureAccountStore()

    private static let service = "com.kdt.livecontainer.extratools"

    private(set) var status = SecureAccountStoreStatus(mode: .iCloudKeychain, reason: nil)

    private init() { }

    /// Writes and deletes a probe item to learn which keychain this build can
    /// use. Called once when Settings or the module starts.
    @discardableResult
    func probe() -> SecureAccountStoreStatus {
        let probeAccount = "__extratools_probe__"
        let probeValue = Data("ok".utf8)
        do {
            try write(probeValue, account: probeAccount, synchronizable: true)
            try delete(account: probeAccount, synchronizable: true)
            status = SecureAccountStoreStatus(mode: .iCloudKeychain, reason: nil)
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            status = SecureAccountStoreStatus(
                mode: .localKeychain,
                reason: "iCloud Keychain is not available for this build, so credentials stay in the local keychain. \(reason)"
            )
        }
        return status
    }

    /// Saves a value. Tries iCloud Keychain first, then falls back once.
    func save(_ data: Data, account: String) throws {
        do {
            try write(data, account: account, synchronizable: true)
            status = SecureAccountStoreStatus(mode: .iCloudKeychain, reason: nil)
        } catch let error as SecureAccountStoreError {
            guard case .keychain(let code) = error, Self.isEntitlementProblem(code) else { throw error }
            try write(data, account: account, synchronizable: false)
            status = SecureAccountStoreStatus(
                mode: .localKeychain,
                reason: "iCloud Keychain is not available for this build, so credentials stay in the local keychain."
            )
        }
    }

    /// Reads a value from the mode that is currently in use.
    func load(account: String) throws -> Data? {
        if let data = try read(account: account, synchronizable: true) {
            return data
        }
        return try read(account: account, synchronizable: false)
    }

    func delete(account: String) throws {
        try? delete(account: account, synchronizable: true)
        try delete(account: account, synchronizable: false)
    }

    // MARK: - SecItem

    private func baseQuery(account: String, synchronizable: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
        query[kSecAttrSynchronizable as String] = synchronizable ? kCFBooleanTrue : kCFBooleanFalse
        return query
    }

    private func write(_ data: Data, account: String, synchronizable: Bool) throws {
        var query = baseQuery(account: account, synchronizable: synchronizable)
        let status = SecItemCopyMatching(query as CFDictionary, nil)

        switch status {
        case errSecSuccess:
            let attributes: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw SecureAccountStoreError.keychain(updateStatus)
            }
        case errSecItemNotFound:
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecureAccountStoreError.keychain(addStatus)
            }
        default:
            throw SecureAccountStoreError.keychain(status)
        }
    }

    private func read(account: String, synchronizable: Bool) throws -> Data? {
        var query = baseQuery(account: account, synchronizable: synchronizable)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            return item as? Data
        case errSecItemNotFound:
            return nil
        case let code where Self.isEntitlementProblem(code):
            return nil
        default:
            throw SecureAccountStoreError.keychain(status)
        }
    }

    private func delete(account: String, synchronizable: Bool) throws {
        let status = SecItemDelete(baseQuery(account: account, synchronizable: synchronizable) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecureAccountStoreError.keychain(status)
        }
    }

    /// `errSecMissingEntitlement` covers a stripped iCloud entitlement. The
    /// other two codes show up when the keychain access group is rewritten by
    /// the signing tool.
    private static func isEntitlementProblem(_ status: OSStatus) -> Bool {
        status == errSecMissingEntitlement
            || status == errSecNotAvailable
            || status == errSecParam
    }
}
