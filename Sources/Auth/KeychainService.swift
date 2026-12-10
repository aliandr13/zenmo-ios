import Foundation
import Security

/// Where the session's tokens persist between launches. The app uses `KeychainService`; tests pass an in-memory store,
/// so a test run never touches the tokens of the dev session in the simulator's Keychain.
protocol TokenStore: Sendable {
    func saveTokens(access: String, refresh: String)
    func loadTokens() -> (access: String, refresh: String)?
    func clearTokens()
}

/// Tokens in the Keychain (the web UI keeps its session via an HttpOnly refresh cookie instead).
struct KeychainService: TokenStore {
    private let accessTokenKey: String
    private let refreshTokenKey: String

    /// - Parameter keyPrefix: prefix of the two Keychain item names. The app keeps the default; a test passes its own,
    ///   so it neither reads nor overwrites the app's items.
    init(keyPrefix: String = "com.zenmo") {
        accessTokenKey = "\(keyPrefix).accessToken"
        refreshTokenKey = "\(keyPrefix).refreshToken"
    }

    func saveTokens(access: String, refresh: String) {
        set(access, forKey: accessTokenKey)
        set(refresh, forKey: refreshTokenKey)
    }

    func loadTokens() -> (access: String, refresh: String)? {
        guard let access = get(forKey: accessTokenKey),
              let refresh = get(forKey: refreshTokenKey) else { return nil }
        return (access, refresh)
    }

    func clearTokens() {
        delete(forKey: accessTokenKey)
        delete(forKey: refreshTokenKey)
    }

    // MARK: - Private primitives

    private func set(_ value: String, forKey key: String) {
        let data = Data(value.utf8)
        delete(forKey: key)
        let attrs: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
            kSecValueData: data,
        ]
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private func get(forKey key: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func delete(forKey key: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
