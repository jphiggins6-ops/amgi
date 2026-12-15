//
//  KeychainHelper.swift
//  AnkiSync
//
//  Created by Vladimir Gusev on 27.03.2026.
//

public import Foundation
import AnkiKit
import Security

/// Sync identity (endpoint, host key, username, shard) is **per-profile**:
/// every item is stored under `<base>__<profileID>`, where the profile id is
/// the same `amgi.selectedUser` anchor that scopes sync prefs. Processes
/// without a profile registry (the watch app) resolve to "default".
public enum KeychainHelper: Sendable {
    private static let service = "com.ankiapp.sync"
    private static let hostKeyAccount = "sync-host-key"
    private static let usernameAccount = "sync-username"
    private static let endpointAccount = "sync-endpoint"
    private static let currentEndpointAccount = "sync-current-endpoint"
    private static let defaultProfileID = ProfileScope.defaultID

    private static func currentProfileID() -> String {
        ProfileScope.current()
    }

    /// Deletes every sync item belonging to `profileID`.
    ///
    /// Takes the id explicitly rather than reading the current anchor,
    /// because the caller that needs this — removing a profile — is by
    /// definition not operating on the selected profile.
    public static func deleteAll(forProfile profileID: String) {
        for base in [hostKeyAccount, usernameAccount, endpointAccount, currentEndpointAccount] {
            deleteRaw(account: "\(base)__\(profileID)")
        }
    }

    private static func scoped(_ base: String) -> String {
        "\(base)__\(currentProfileID())"
    }

    // MARK: - Host Key

    public static func saveHostKey(_ key: String) throws {
        try save(account: hostKeyAccount, value: key)
    }

    public static func loadHostKey() -> String? {
        load(account: hostKeyAccount)
    }

    public static func deleteHostKey() {
        delete(account: hostKeyAccount)
    }

    // MARK: - Username

    public static func saveUsername(_ username: String) throws {
        try save(account: usernameAccount, value: username)
    }

    public static func loadUsername() -> String? {
        load(account: usernameAccount)
    }

    public static func deleteUsername() {
        delete(account: usernameAccount)
    }

    // MARK: - Endpoint

    public static func saveEndpoint(_ url: String) throws {
        try save(account: endpointAccount, value: url)
    }

    public static func loadEndpoint() -> String? {
        load(account: endpointAccount)
    }

    public static func deleteEndpoint() {
        delete(account: endpointAccount)
    }

    // MARK: - Current Endpoint
    //
    // Last shard URL the sync server redirected us to. AnkiWeb pins
    // upload/download to a specific shard (e.g. sync5.ankiweb.net) and only
    // emits the redirect on the meta path, so subsequent FullUploadOrDownload
    // calls must already point at the shard. Kept separate from the
    // user-configured endpoint so changing servers can reset it cleanly.

    public static func saveCurrentEndpoint(_ url: String) throws {
        try save(account: currentEndpointAccount, value: url)
    }

    public static func loadCurrentEndpoint() -> String? {
        load(account: currentEndpointAccount)
    }

    public static func deleteCurrentEndpoint() {
        delete(account: currentEndpointAccount)
    }

    // MARK: - Internal

    private static func save(account: String, value: String) throws {
        try saveRaw(account: scoped(account), value: value)
    }

    private static func load(account: String) -> String? {
        if let value = loadRaw(account: scoped(account)) { return value }
        // Legacy migration: pre-profile items were stored unscoped and belong
        // to the original "default" profile. Move on first read from default;
        // other profiles must not inherit them — that was the shared-login bug.
        guard currentProfileID() == defaultProfileID,
              let legacy = loadRaw(account: account) else { return nil }
        // Only retire the legacy item once the scoped copy is confirmed
        // written — deleting it unconditionally destroyed a working login
        // whenever the save failed.
        do {
            try saveRaw(account: scoped(account), value: legacy)
            deleteRaw(account: account)
        } catch {
            // Keep the legacy item; migration retries on the next read.
        }
        return legacy
    }

    private static func delete(account: String) {
        deleteRaw(account: scoped(account))
    }

    private static func saveRaw(account: String, value: String) throws {
        // On the Mac there are two keychains to try (see KeychainPlacement);
        // the first that takes the item wins. Anything already stored in the
        // other one is removed so a stale copy can't be read back later.
        var lastStatus: OSStatus = errSecSuccess
        for (index, placement) in KeychainPlacement.all.enumerated() {
            let status = saveRaw(account: account, value: value, placement: placement)
            if status == errSecSuccess {
                for other in KeychainPlacement.all.indices where other != index {
                    deleteRaw(account: account, placement: KeychainPlacement.all[other])
                }
                return
            }
            lastStatus = status
        }
        throw KeychainError.saveFailed(lastStatus)
    }

    private static func saveRaw(account: String, value: String, placement: [String: Any]) -> OSStatus {
        let data = Data(value.utf8)
        var identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        identity.merge(placement) { $1 }

        // Update in place when the item exists. The previous
        // delete-then-add lost the old value outright if SecItemAdd then
        // failed, and every caller discards the error — so a failed write
        // silently wiped the endpoint or host key and sync fell through to
        // an empty endpoint string.
        let updateStatus = SecItemUpdate(
            identity as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        guard updateStatus == errSecItemNotFound else { return updateStatus }

        var insert = identity
        insert[kSecValueData as String] = data
        // ThisDeviceOnly: the sync host key is re-obtainable by logging in
        // again, so there is no reason to let it ride an encrypted backup
        // onto a different device. (The Mac's login keychain has no such
        // setting; KeychainPlacement leaves it out there.)
        if KeychainPlacement.usesAccessibility(placement) {
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        return SecItemAdd(insert as CFDictionary, nil)
    }

    private static func loadRaw(account: String) -> String? {
        for placement in KeychainPlacement.all {
            var query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            query.merge(placement) { $1 }
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data {
                return String(data: data, encoding: .utf8)
            }
        }
        return nil
    }

    private static func deleteRaw(account: String) {
        for placement in KeychainPlacement.all {
            deleteRaw(account: account, placement: placement)
        }
    }

    private static func deleteRaw(account: String, placement: [String: Any]) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        query.merge(placement) { $1 }
        SecItemDelete(query as CFDictionary)
    }
}

public enum KeychainError: Error, Sendable, LocalizedError {
    case saveFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .saveFailed(let status):
            let reason = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "unknown error"
            return "Couldn't save to the Keychain: \(reason) (\(status))."
        }
    }
}

/// Which keychain the items live in.
///
/// On iPhone (and the watch) there is only one. The Mac app (Mac Catalyst)
/// has two: the iPhone-style data protection keychain, which a Mac app can
/// use only when its signing carries a keychain access group (without one
/// every save fails with errSecMissingEntitlement), and the ordinary login
/// keychain. The Mac tries the login keychain first, then the other.
enum KeychainPlacement {
    #if targetEnvironment(macCatalyst)
    static var all: [[String: Any]] {
        [
            [kSecUseDataProtectionKeychain as String: false],
            [kSecUseDataProtectionKeychain as String: true],
        ]
    }
    #else
    static var all: [[String: Any]] { [[:]] }
    #endif

    /// The login keychain has no "this device only" setting.
    static func usesAccessibility(_ placement: [String: Any]) -> Bool {
        placement[kSecUseDataProtectionKeychain as String] as? Bool != false
    }
}
