import Foundation
import Security

/// Settings shared by the app and the share extension through the App Group
/// "group.com.brief4you.app" (see the .entitlements files).
nonisolated enum AppGroup {
    static let id = "group.com.brief4you.app"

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

/// Thread-safe cache of server-edited UI text overrides shared via AppGroup UserDefaults.
/// Falls back seamlessly to bundled Localizable.xcstrings strings when no override exists.
nonisolated enum TextOverrides {
    private static let cacheKey = "ui_texts_overrides_cache_v1"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memory: [String: [String: String]]?
    nonisolated(unsafe) private static var cachedETag: String?

    private struct CachePayload: Codable {
        let version: Int
        let etag: String?
        let overrides: [String: [String: String]]
    }

    private struct ServerResponse: Decodable {
        let version: Int
        let overrides: [String: [String: String]]
    }

    private static func loadLocked() -> [String: [String: String]] {
        if let memory { return memory }
        if let data = AppGroup.defaults.data(forKey: cacheKey),
           let decoded = try? JSONDecoder().decode(CachePayload.self, from: data) {
            memory = decoded.overrides
            cachedETag = decoded.etag
            return decoded.overrides
        }
        memory = [:]
        return [:]
    }

    static func override(for key: String, lang: String) -> String? {
        lock.withLock {
            loadLocked()[lang]?[key]
        }
    }

    /// Revalidates cached iOS text overrides against GET /api/texts?platform=ios using ETag.
    /// Returns true if the overrides changed.
    @discardableResult
    static func refresh(baseURL: URL) async -> Bool {
        var components = URLComponents(url: baseURL.appendingPathComponent("api/texts"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "platform", value: "ios")]
        guard let url = components?.url else { return false }

        var request = URLRequest(url: url, timeoutInterval: 15)
        let etag = lock.withLock { cachedETag }
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if http.statusCode == 304 { return false }
            guard (200...299).contains(http.statusCode) else { return false }
            let server = try JSONDecoder().decode(ServerResponse.self, from: data)
            let newETag = http.value(forHTTPHeaderField: "ETag")
            let payload = CachePayload(version: server.version, etag: newETag, overrides: server.overrides)
            if let encoded = try? JSONEncoder().encode(payload) {
                AppGroup.defaults.set(encoded, forKey: cacheKey)
            }
            lock.withLock {
                memory = server.overrides
                cachedETag = newETag
            }
            return true
        } catch {
            return false
        }
    }
}

/// Translates a text of the app into the language chosen in the profile.
/// Checks server-edited overrides first; falls back to Localizable.xcstrings.
nonisolated func L(_ key: String.LocalizationValue) -> String {
    let language = AppLanguage.current
    let rawKey = String(describing: key)
    if let overridden = TextOverrides.override(for: rawKey, lang: language.rawValue), !overridden.isEmpty {
        return overridden
    }
    return String(localized: key, bundle: AppLanguage.bundles[language] ?? .main, locale: language.locale)
}

/// Keeps the sign-in token in the keychain, shared with the share extension through the App Group.
nonisolated enum TokenStore {
    private static let service = "com.brief4you.app.auth"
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

/// Compact, offline-first snapshot shared between the main Brief4you app and the Home Screen widget.
nonisolated struct WidgetSnapshot: Codable, Sendable {
    var timeReclaimedSeconds: Int
    var milestoneProgress: Double
    var nextMilestoneHours: Int?
    var latestPodcastTitle: String?
    var latestPodcastDurationSeconds: Int?
    var latestPodcastID: String?
    var briefsTodayCount: Int
    var updatedAt: Date
    var isPlaying: Bool? = false

    private static let key = "brief4you_widget_snapshot_v1"

    static func save(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        AppGroup.defaults.set(data, forKey: key)
    }

    static func setPlaying(_ playing: Bool, podcastID: String? = nil) {
        var snap = load() ?? placeholder
        snap.isPlaying = playing
        if let podcastID { snap.latestPodcastID = podcastID }
        snap.updatedAt = Date()
        save(snap)
    }

    static func load() -> WidgetSnapshot? {
        guard let data = AppGroup.defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static let placeholder = WidgetSnapshot(
        timeReclaimedSeconds: 14 * 3600 + 47 * 60,
        milestoneProgress: 0.59,
        nextMilestoneHours: 25,
        latestPodcastTitle: "Morning AI Brief",
        latestPodcastDurationSeconds: 8 * 60 + 12,
        latestPodcastID: nil,
        briefsTodayCount: 3,
        updatedAt: Date()
    )
}
