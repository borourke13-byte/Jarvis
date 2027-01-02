import Foundation
import Security

/// Where the hub is and how to sign in to it. The address lives in
/// UserDefaults; the access token lives only in the Keychain.
struct HubSettings {
    static let defaultAddress = "http://homeassistant.local"
    private static let addressKey = "hubAddress"
    private static let awayAddressKey = "hubAwayAddress"
    private static let useAwayKey = "hubUseAway"
    private static let tokenAccount = "hubAccessToken"

    var address: String {
        didSet { UserDefaults.standard.set(address, forKey: Self.addressKey) }
    }

    /// The hub's address from outside the house, such as the Home Assistant
    /// Cloud address "https://xxxx.ui.nabu.casa". Empty when there is none.
    var awayAddress: String {
        didSet { UserDefaults.standard.set(awayAddress, forKey: Self.awayAddressKey) }
    }

    /// True while Jarvis is using the away address. Remembered so the app
    /// starts on whichever address worked last.
    var useAway: Bool {
        didSet { UserDefaults.standard.set(useAway, forKey: Self.useAwayKey) }
    }

    var hasAwayAddress: Bool { Self.url(from: awayAddress) != nil }

    var hasToken: Bool { Keychain.read(account: Self.tokenAccount) != nil }

    var token: String? { Keychain.read(account: Self.tokenAccount) }

    init() {
        address = UserDefaults.standard.string(forKey: Self.addressKey) ?? Self.defaultAddress
        awayAddress = UserDefaults.standard.string(forKey: Self.awayAddressKey) ?? ""
        useAway = UserDefaults.standard.bool(forKey: Self.useAwayKey)
    }

    func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(account: Self.tokenAccount)
        } else {
            Keychain.save(trimmed, account: Self.tokenAccount)
        }
    }

    func forgetToken() {
        Keychain.delete(account: Self.tokenAccount)
    }

    /// The address in use now: the away address while useAway is on and one
    /// is set, otherwise the home address.
    var baseURL: URL? {
        if useAway, let away = Self.url(from: awayAddress, defaultScheme: "https") { return away }
        return Self.url(from: address)
    }

    /// "homeassistant.local" becomes "http://homeassistant.local", with no trailing slash.
    static func url(from address: String, defaultScheme: String = "http") -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = defaultScheme + "://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text)
    }

    var webSocketURL: URL? {
        guard let base = baseURL, var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = (parts.scheme?.lowercased() == "https") ? "wss" : "ws"
        parts.path = (parts.path.isEmpty ? "" : parts.path) + "/api/websocket"
        return parts.url
    }
}

enum Keychain {
    private static let service = "Jarvis"

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func save(_ value: String, account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
        var query = baseQuery(account: account)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
    }

    static func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}
