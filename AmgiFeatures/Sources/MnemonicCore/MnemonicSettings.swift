//
//  MnemonicSettings.swift
//  MnemonicCore
//

import Foundation
import Security

/// Picture settings. Quality and model live in UserDefaults; the API key
/// lives in the Keychain (`MnemonicAPIKey`) and never anywhere else.
public enum MnemonicSettings {
    public enum Quality: String, CaseIterable, Identifiable, Sendable {
        case low, medium, high

        public var id: String { rawValue }

        /// Rough price per 1024×1024 picture, from third-party trackers in
        /// September 2026. OpenAI's pricing page is the source of truth.
        public var roughCost: String {
            switch self {
            case .low: return "about 1¢"
            case .medium: return "about 3–4¢"
            case .high: return "about 13–17¢"
            }
        }
    }

    /// `gpt-image-1` retires on 23 October 2026, so it is not the default.
    public static let defaultModel = "gpt-image-1.5"

    static let qualityKey = "mnemonic_openai_quality"
    static let modelKey = "mnemonic_openai_model"

    /// Medium by default: a mnemonic has to be clear, not beautiful, and
    /// low quality can blur the one detail the picture exists to show.
    public static var quality: Quality {
        get { UserDefaults.standard.string(forKey: qualityKey).flatMap(Quality.init(rawValue:)) ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: qualityKey) }
    }

    /// Editable, so a retired model is a settings change, not a new build.
    public static var model: String {
        get {
            let stored = UserDefaults.standard.string(forKey: modelKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return stored.isEmpty ? defaultModel : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: modelKey) }
    }
}

/// The OpenAI API key, in the Keychain. Deliberately not profile-scoped:
/// the key belongs to the person paying, not to a collection.
public enum MnemonicAPIKey {
    static let item = KeychainKey(service: "com.amgiapp.mnemonic", account: "openai-api-key")

    public static func load() -> String? { item.load() }
    public static func save(_ key: String) throws { try item.save(key) }
    public static func delete() { item.delete() }
}

/// The Google Gemini API key, for hands-free mode's AI voice. In the
/// Keychain, like the OpenAI key, and likewise not profile-scoped.
public enum GeminiAPIKey {
    static let item = KeychainKey(service: "com.amgiapp.gemini", account: "gemini-api-key")

    public static func load() -> String? { item.load() }
    public static func save(_ key: String) throws { try item.save(key) }
    public static func delete() { item.delete() }

    /// Google's two kinds of key, told apart by how they start. Since
    /// September 2026 the Gemini API takes only auth keys.
    public enum Kind: Sendable {
        /// "AQ.": bound to a service account, made by Google AI Studio.
        case auth
        /// "AIza": the older kind, which Gemini now refuses.
        case standard
        case unknown
    }

    public static func kind(of key: String) -> Kind {
        if key.hasPrefix("AQ.") { return .auth }
        if key.hasPrefix("AIza") { return .standard }
        return .unknown
    }
}

/// An API key kept in the Keychain as a generic password.
struct KeychainKey: Sendable {
    let service: String
    let account: String

    /// Where the key may live. On iPhone there's one keychain. The Mac app
    /// has two: the ordinary login keychain, tried first, and the
    /// iPhone-style one, which only works when the Mac build's signing
    /// carries a keychain access group.
    #if targetEnvironment(macCatalyst)
    private static var placements: [[String: Any]] {
        [
            [kSecUseDataProtectionKeychain as String: false],
            [kSecUseDataProtectionKeychain as String: true],
        ]
    }
    #else
    private static var placements: [[String: Any]] { [[:]] }
    #endif

    private func identity(_ placement: [String: Any]) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        query.merge(placement) { $1 }
        return query
    }

    func load() -> String? {
        for placement in Self.placements {
            var query = identity(placement)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data,
                  let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty
            else { continue }
            return key
        }
        return nil
    }

    /// Update in place, else add — the same order as `KeychainHelper`, so a
    /// failed write never leaves the old key deleted.
    func save(_ key: String) throws {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        var lastStatus: OSStatus = errSecSuccess
        for (index, placement) in Self.placements.enumerated() {
            let status = save(data, placement: placement)
            if status == errSecSuccess {
                // A stale copy in the other Mac keychain would shadow this one.
                for other in Self.placements.indices where other != index {
                    SecItemDelete(identity(Self.placements[other]) as CFDictionary)
                }
                return
            }
            lastStatus = status
        }
        throw MnemonicError.keychain(lastStatus)
    }

    private func save(_ data: Data, placement: [String: Any]) -> OSStatus {
        let item = identity(placement)
        let updateStatus = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard updateStatus == errSecItemNotFound else { return updateStatus }

        var insert = item
        insert[kSecValueData as String] = data
        // ThisDeviceOnly: a paid API key shouldn't ride a backup onto
        // another device without the owner re-entering it. AfterFirstUnlock:
        // hands-free mode reads it with the screen locked. The Mac's login
        // keychain has no such setting, so it's left out there.
        if placement[kSecUseDataProtectionKeychain as String] as? Bool != false {
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        return SecItemAdd(insert as CFDictionary, nil)
    }

    func delete() {
        for placement in Self.placements {
            SecItemDelete(identity(placement) as CFDictionary)
        }
    }
}
