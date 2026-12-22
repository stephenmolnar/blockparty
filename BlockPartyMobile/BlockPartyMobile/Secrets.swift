import Foundation
import Security

/// iPhone credential store. Each user brings their own Spotify Client ID;
/// that plus the Last.fm login (for automatic re-sign-in)
/// live in this app's Keychain, device-only. Same surface as the Mac app's
/// Vault-backed Secrets so the shared core doesn't care which it's talking to.
enum Secrets {
    static let service = Bundle.main.bundleIdentifier ?? "BlockPartyMobile"
    static let approvalHint = ""

    static var spotifyClientId: String? { read("spotifyClientId") }
    static var lastfmUsername: String? { read("lastfmUsername") }
    static var lastfmPassword: String? { read("lastfmPassword") }

    static func bootstrap() {}

    static func read(_ id: String) -> String? {
        if Demo.on { return id == "blockpartySession" ? nil : "demo" }
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data, let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    /// Saves (or, for an empty value, removes) a credential.
    @discardableResult
    static func write(_ id: String, _ value: String) -> Bool {
        if Demo.on { return true }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
        ]
        SecItemDelete(base as CFDictionary)
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(v.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// The Mac's Vault client caches misses; the Keychain is read live.
    static func forget(_ id: String) {}

    static func lastError(for id: String) -> String { "not set" }
}
