import Foundation
import Security

/// Settings shared by the app and the share extension through the App Group
/// "group.com.example999.MyTestApp" (see the .entitlements files).
nonisolated enum AppGroup {
    static let id = "group.com.example999.MyTestApp"

    /// Falls back to the app's own settings if the App Group isn't available (e.g. unsigned builds).
    nonisolated(unsafe) static let defaults: UserDefaults = UserDefaults(suiteName: id) ?? .standard

    private static let lastShareMutationKey = "lastShareMutationAt"

    /// Recorded by the Share Extension after saving a link or subscribing to a feed so the main app
    /// refreshes immediately on return (bypassing foreground cooldown).
    static func markExternalMutation() {
        defaults.set(Date().timeIntervalSince1970, forKey: lastShareMutationKey)
    }

    static var lastExternalMutation: Date? {
        let ts = defaults.double(forKey: lastShareMutationKey)
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }
}

/// The two languages of the app. The whole UI follows the language chosen in the profile,
/// not the language of the phone.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case french = "fr"

    var id: String { rawValue }

    /// Shown in the language picker, always in its own language.
    var nativeName: String {
        switch self {
        case .english: "English"
        case .french: "Français"
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }

    private static let key = "language"

    /// The saved choice, or the phone's language the first time (French if the phone is in French).
    static var current: AppLanguage {
        get {
            if let saved = AppGroup.defaults.string(forKey: key), let language = AppLanguage(rawValue: saved) {
                return language
            }
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.hasPrefix("fr") ? .french : .english
        }
        set {
            AppGroup.defaults.set(newValue.rawValue, forKey: key)
        }
    }

    /// The compiled translations of each language (from Localizable.xcstrings).
    fileprivate static let bundles: [AppLanguage: Bundle] = Dictionary(
        uniqueKeysWithValues: allCases.map { language in
            let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj")
            return (language, path.flatMap(Bundle.init(path:)) ?? .main)
        }
    )
}

/// Translates a text of the app into the language chosen in the profile.
/// The English text is the key; French translations live in Localizable.xcstrings.
nonisolated func L(_ key: String.LocalizationValue) -> String {
    let language = AppLanguage.current
    return String(localized: key, bundle: AppLanguage.bundles[language] ?? .main, locale: language.locale)
}

/// Keeps the sign-in token in the keychain, shared with the share extension through the App Group.
nonisolated enum TokenStore {
    private static let service = "com.example999.MyTestApp.auth"
    private static let account = "session-token"

    /// With `shared`, the item lives in the App Group's keychain group, so the extension can read it.
    /// Unsigned builds (no entitlements) can only use the app's own keychain.
    private static func query(shared: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if shared { query[kSecAttrAccessGroup as String] = AppGroup.id }
        return query
    }

    static var token: String? {
        for shared in [true, false] {
            var query = query(shared: shared)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
               let data = result as? Data, let token = String(data: data, encoding: .utf8) {
                return token
            }
        }
        return nil
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        delete()
        for shared in [true, false] {
            var query = query(shared: shared)
            query[kSecValueData as String] = Data(token.utf8)
            // Readable by the share extension too, but only after the phone was unlocked once.
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecSuccess { return true }
            if status != errSecMissingEntitlement { return false }
        }
        return false
    }

    static func delete() {
        SecItemDelete(query(shared: true) as CFDictionary)
        SecItemDelete(query(shared: false) as CFDictionary)
    }
}

extension Date {
    /// "4 May 2026 at 09:12" in the app's language.
    nonisolated var appFormatted: String {
        formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(AppLanguage.current.locale))
    }
}
