import Foundation
import Observation

// Admin podcast voice settings (podcast contract v1.3): which voice and direction are sent to Google or
// Fish Audio with the script, for each service and language.

/// Any JSON value, used for the parts of the answer the app only shows (request previews, rates, notes).
nonisolated enum JSONValue: Decodable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    var number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    private var foundation: Any {
        switch self {
        case .string(let value): value
        case .number(let value): value == value.rounded() && abs(value) < 1e15 ? Int(value) as Any : value
        case .bool(let value): value
        case .null: NSNull()
        case .array(let values): values.map(\.foundation)
        case .object(let object): object.mapValues(\.foundation)
        }
    }

    /// Indented JSON, keys sorted, as sent to the provider.
    var prettyText: String {
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        guard let data = try? JSONSerialization.data(withJSONObject: foundation, options: options) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Every text in this value: itself, or the texts of a list.
    var texts: [String] {
        switch self {
        case .string(let value): value.isEmpty ? [] : [value]
        case .array(let values): values.flatMap(\.texts)
        default: []
        }
    }
}

/// One speaker's voice: `settings[provider][language].roles[role]`.
nonisolated struct TTSRole: Codable, Sendable, Equatable {
    var voiceID: String
    /// e.g. "Clémence (Fish Official)".
    var label: String
    /// Gemini `speech_metadata.style`, or Fish Audio's `[bracket]` direction.
    var style: String

    init(voiceID: String, label: String = "", style: String = "") {
        self.voiceID = voiceID
        self.label = label
        self.style = style
    }

    enum CodingKeys: String, CodingKey {
        case label, style
        case voiceID = "voice_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        voiceID = ((try? container.decodeIfPresent(String.self, forKey: .voiceID)) ?? nil) ?? ""
        label = ((try? container.decodeIfPresent(String.self, forKey: .label)) ?? nil) ?? ""
        style = ((try? container.decodeIfPresent(String.self, forKey: .style)) ?? nil) ?? ""
    }

    /// What the screens call this voice.
    var displayName: String { label.isEmpty ? voiceID : label }
}

/// The voices of one service in one language: `settings[provider][language]`.
nonisolated struct TTSLanguageSettings: Codable, Sendable, Equatable {
    var roles: [String: TTSRole]
    /// Fish Audio `prosody.speed` (nil for Google).
    var speed: Double?

    init(roles: [String: TTSRole], speed: Double? = nil) {
        self.roles = roles
        self.speed = speed
    }

    enum CodingKeys: String, CodingKey { case roles, speed }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        roles = ((try? container.decodeIfPresent([String: TTSRole].self, forKey: .roles)) ?? nil) ?? [:]
        speed = try? container.decodeIfPresent(Double.self, forKey: .speed)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(roles, forKey: .roles)
        try container.encodeIfPresent(speed, forKey: .speed)
    }

    /// narrator, A, B first, then any other role the server adds.
    var orderedRoles: [String] {
        let known = ["narrator", "A", "B"]
        return known.filter { roles[$0] != nil } + roles.keys.filter { !known.contains($0) }.sorted()
    }
}

/// GET /api/podcast-tts-settings.
nonisolated struct PodcastVoiceSettings: Decodable, Sendable, Equatable {
    typealias Table = [String: [String: TTSLanguageSettings]]

    var settings: Table
    var defaults: Table
    var previews: JSONValue?
    var rates: JSONValue?
    var notes: JSONValue?
    /// Sent after a save, e.g. when the service couldn't confirm a new voice.
    var warnings: [String] = []

    init(settings: Table, defaults: Table = [:], previews: JSONValue? = nil, rates: JSONValue? = nil, notes: JSONValue? = nil) {
        self.settings = settings
        self.defaults = defaults
        self.previews = previews
        self.rates = rates
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey { case settings, defaults, previews, rates, notes, warnings }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        settings = ((try? container.decodeIfPresent(Table.self, forKey: .settings)) ?? nil) ?? [:]
        defaults = ((try? container.decodeIfPresent(Table.self, forKey: .defaults)) ?? nil) ?? [:]
        previews = try? container.decodeIfPresent(JSONValue.self, forKey: .previews)
        rates = try? container.decodeIfPresent(JSONValue.self, forKey: .rates)
        notes = try? container.decodeIfPresent(JSONValue.self, forKey: .notes)
        warnings = ((try? container.decodeIfPresent(JSONValue.self, forKey: .warnings)) ?? nil)?.texts ?? []
    }

    func current(_ provider: Podcast.Provider, _ language: String) -> TTSLanguageSettings? {
        settings[provider.rawValue]?[language]
    }

    /// nil when the server didn't send its defaults.
    func isDefault(_ provider: Podcast.Provider, _ language: String) -> Bool? {
        guard let defaults = defaults[provider.rawValue]?[language] else { return nil }
        return current(provider, language) == defaults
    }

    /// The exact request sent with each piece of audio, per style (one narrator first).
    func previews(_ provider: Podcast.Provider, _ language: String) -> [(style: String, text: String)] {
        guard case .object(let styles)? = previews?[provider.rawValue]?[language] else { return [] }
        let order = Podcast.Style.allCases.map(\.rawValue)
        return styles
            .sorted { (order.firstIndex(of: $0.key) ?? 99, $0.key) < (order.firstIndex(of: $1.key) ?? 99, $1.key) }
            .map { (style: $0.key, text: $0.value.prettyText) }
    }

    /// Words per minute used to plan the script length.
    func rate(_ provider: Podcast.Provider, _ language: String, _ style: Podcast.Style) -> Double? {
        rates?[provider.rawValue]?[language]?[style.rawValue]?.number
    }

    /// The server's notes for this service and language (general notes included).
    func notes(_ provider: Podcast.Provider, _ language: String) -> [String] {
        guard let notes else { return [] }
        if case .object(let object) = notes {
            var texts = object.filter { $0.key != Podcast.Provider.google.rawValue && $0.key != Podcast.Provider.fish.rawValue }
                .sorted { $0.key < $1.key }
                .flatMap { $0.value.texts }
            if let forProvider = object[provider.rawValue] {
                texts += forProvider.texts + (forProvider[language]?.texts ?? [])
            }
            return texts
        }
        return notes.texts
    }
}

/// One voice from GET /api/podcast-voices.
nonisolated struct ProviderVoice: Decodable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let languages: [String]
    let gender: String?
    let description: String?
    let author: String?
    let official: Bool
    let sampleURL: String?

    enum CodingKeys: String, CodingKey {
        case id, name, languages, gender, description, author, official
        case sampleURL = "sample_url"
    }

    init(id: String, name: String, languages: [String] = [], gender: String? = nil, description: String? = nil,
         author: String? = nil, official: Bool = false, sampleURL: String? = nil) {
        self.id = id
        self.name = name
        self.languages = languages
        self.gender = gender
        self.description = description
        self.author = author
        self.official = official
        self.sampleURL = sampleURL
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = ServerID.single(container, .id) ?? ""
        let rawName = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? nil
        name = rawName.flatMap { $0.isEmpty ? nil : $0 } ?? id
        languages = ((try? container.decodeIfPresent([String].self, forKey: .languages)) ?? nil) ?? []
        gender = try? container.decodeIfPresent(String.self, forKey: .gender)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        author = try? container.decodeIfPresent(String.self, forKey: .author)
        official = ((try? container.decodeIfPresent(Bool.self, forKey: .official)) ?? nil) ?? false
        sampleURL = try? container.decodeIfPresent(String.self, forKey: .sampleURL)
    }
}

nonisolated struct ProviderVoiceList: Decodable, Sendable {
    let voices: [ProviderVoice]
    let note: String?

    enum CodingKeys: String, CodingKey { case voices, note }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        voices = ((try? container.decodeIfPresent([ProviderVoice].self, forKey: .voices)) ?? nil) ?? []
        note = try? container.decodeIfPresent(String.self, forKey: .note)
    }
}

extension LinksAPI {
    static func podcastVoiceSettings() async throws -> PodcastVoiceSettings {
        try decode(await send("GET", "/api/podcast-tts-settings"))
    }

    /// Saves only the given services and languages (the server accepts a partial table).
    static func updatePodcastVoiceSettings(_ changes: PodcastVoiceSettings.Table) async throws -> PodcastVoiceSettings {
        try decode(await send("PUT", "/api/podcast-tts-settings", body: changes))
    }

    static func resetPodcastVoiceSettings(provider: Podcast.Provider, language: String) async throws {
        _ = try await send("DELETE", "/api/podcast-tts-settings" + query(["provider": provider.rawValue, "language": language]))
    }

    static func podcastVoices(provider: Podcast.Provider, language: String, search: String, officialOnly: Bool) async throws -> ProviderVoiceList {
        var items = ["provider": provider.rawValue, "language": language]
        let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty { items["q"] = search }
        if officialOnly { items["official"] = "true" }
        return try decode(await send("GET", "/api/podcast-voices" + query(items)))
    }

    /// "?a=1&b=2", sorted so the requests are predictable.
    static func query(_ items: [String: String]) -> String {
        guard !items.isEmpty else { return "" }
        var components = URLComponents()
        components.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.percentEncodedQuery.map { "?" + $0 } ?? ""
    }

    /// A voice sample's address (the server may send it relative to itself).
    static func sampleURL(_ value: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: value, relativeTo: URL(string: base + "/")) else { return nil }
        return url.absoluteURL
    }
}

/// The voices card in Prompts (admins only). Edits stay on the iPhone until Save.
@MainActor
@Observable
final class PodcastVoicesModel {
    private(set) var saved: PodcastVoiceSettings?
    private(set) var isSaving = false
    var error: String?
    /// The server's warnings from the last save.
    var warnings: [String] = []
    var provider: Podcast.Provider = .google
    var language: String = AppLanguage.current.rawValue
    /// Edited settings, per "provider/language".
    private(set) var drafts: [String: TTSLanguageSettings] = [:]

    private func key(_ provider: Podcast.Provider, _ language: String) -> String { "\(provider.rawValue)/\(language)" }

    /// Hidden when the server has no voice settings (older server, or not an admin).
    func load(_ app: AppModel) async {
        guard let settings = try? await LinksAPI.podcastVoiceSettings() else { return }
        apply(settings)
    }

    /// Shows freshly loaded settings and drops the edits.
    func apply(_ settings: PodcastVoiceSettings) {
        guard !settings.settings.isEmpty else { return }
        saved = settings
        drafts = [:]
    }

    /// The settings on screen: the edit if any, otherwise the saved ones.
    var draft: TTSLanguageSettings? {
        drafts[key(provider, language)] ?? saved?.current(provider, language)
    }

    func update(_ change: (inout TTSLanguageSettings) -> Void) {
        guard var settings = draft else { return }
        change(&settings)
        drafts[key(provider, language)] = settings
    }

    func setVoice(_ voice: ProviderVoice, for role: String) {
        update { settings in
            var current = settings.roles[role] ?? TTSRole(voiceID: voice.id)
            current.voiceID = voice.id
            current.label = voice.name
            settings.roles[role] = current
        }
    }

    /// Every service and language whose edit differs from what is saved.
    var changes: PodcastVoiceSettings.Table {
        var table: PodcastVoiceSettings.Table = [:]
        for provider in Podcast.Provider.allCases {
            for language in Podcast.SpokenLanguage.allCases.map(\.rawValue) {
                guard let edit = drafts[key(provider, language)], edit != saved?.current(provider, language) else { continue }
                table[provider.rawValue, default: [:]][language] = edit
            }
        }
        return table
    }

    var hasChanges: Bool { !changes.isEmpty }

    func discardChanges() {
        drafts = [:]
        error = nil
    }

    @discardableResult
    func save(_ app: AppModel) async -> Bool {
        let changes = changes
        guard !changes.isEmpty else { return true }
        var warnings: [String] = []
        let saved = await run(app) { warnings = try await LinksAPI.updatePodcastVoiceSettings(changes).warnings }
        if saved { self.warnings = warnings }
        return saved
    }

    /// Puts the default voices back for the service and language on screen.
    @discardableResult
    func reset(_ app: AppModel) async -> Bool {
        let provider = provider, language = language
        return await run(app) { try await LinksAPI.resetPodcastVoiceSettings(provider: provider, language: language) }
    }

    private func run(_ app: AppModel, _ action: () async throws -> Void) async -> Bool {
        isSaving = true
        error = nil
        warnings = []
        defer { isSaving = false }
        do {
            try await action()
            apply(try await LinksAPI.podcastVoiceSettings())
            return true
        } catch {
            self.error = app.handle(error)
            return false
        }
    }
}
