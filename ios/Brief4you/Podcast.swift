import Foundation

/// A podcast made on the server from the analyses of a project's videos (podcast contract v1).
nonisolated struct Podcast: Decodable, Identifiable, Sendable, Equatable {
    /// What the screens show; built from the server's `status` and `stage`.
    enum Status: Sendable, Equatable {
        /// Waiting for its turn on the server.
        case queued
        /// Gemini is writing the script from the videos' analyses.
        case writing
        /// Google or Fish Audio is turning the script into audio.
        case recording
        /// The audio pieces are being joined into one file.
        case assembling
        case ready
        case failed
    }

    enum Provider: String, Sendable, CaseIterable {
        case google, fish

        var name: String {
            switch self {
            case .google: "Google"
            case .fish: "Fish Audio"
            }
        }
    }

    enum Style: String, Sendable, CaseIterable {
        /// One narrator.
        case narrator
        /// Two hosts talking together.
        case twoHosts = "two_hosts"

        var label: String {
            switch self {
            case .narrator: L("One narrator")
            case .twoHosts: L("Two hosts")
            }
        }
    }

    /// The lengths the listener can choose, in minutes.
    static let lengths = [5, 10, 15, 20]

    /// The five pre-determined speech speeds offered when creating a podcast.
    static let speeds: [Double] = [0.8, 0.9, 1.0, 1.1, 1.2]

    static func speedLabel(_ speed: Double) -> String {
        if abs(speed - 1.0) < 0.01 { return "1×" }
        let formatted = speed.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.current.locale))
        return "\(formatted)×"
    }

    /// Spoken podcast languages & regional native accents supported by Fish Audio and Google TTS.
    enum SpokenLanguage: String, Sendable, CaseIterable, Identifiable {
        case french = "fr"
        case englishUK = "en-GB"
        case englishUS = "en"
        case italian = "it"
        case flemish = "nl-BE"
        case portuguese = "pt"
        case spanishSpain = "es-ES"
        case spanishSouthAmerica = "es-LA"
        case german = "de"
        case swedish = "sv"
        case polish = "pl"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .french: L("French")
            case .englishUK: L("English (Great Britain)")
            case .englishUS: L("English (USA)")
            case .italian: L("Italian")
            case .flemish: L("Flemish")
            case .portuguese: L("Portuguese")
            case .spanishSpain: L("Spanish (Spain)")
            case .spanishSouthAmerica: L("Spanish (South America)")
            case .german: L("German")
            case .swedish: L("Swedish")
            case .polish: L("Polish")
            }
        }

        var flag: String {
            switch self {
            case .french: "🇫🇷"
            case .englishUK: "🇬🇧"
            case .englishUS: "🇺🇸"
            case .italian: "🇮🇹"
            case .flemish: "🇧🇪"
            case .portuguese: "🇵🇹"
            case .spanishSpain: "🇪🇸"
            case .spanishSouthAmerica: "🌎"
            case .german: "🇩🇪"
            case .swedish: "🇸🇪"
            case .polish: "🇵🇱"
            }
        }

        var displayLabel: String { "\(flag) \(label)" }

        static func from(_ code: String?) -> SpokenLanguage {
            guard let code, !code.isEmpty else {
                return AppLanguage.current == .french ? .french : .englishUS
            }
            if let exact = SpokenLanguage(rawValue: code) { return exact }
            return code.lowercased().hasPrefix("fr") ? .french : .englishUS
        }
    }

    /// A problem that stopped the podcast (`podcast.error`).
    struct JobError: Decodable, Sendable, Equatable {
        let code: String
        /// Already in the profile language.
        let message: String
        let retryable: Bool
        /// The failed step's outcome is unknown: retrying re-sends it and may be billed again.
        let mayRecharge: Bool

        init(code: String, message: String, retryable: Bool, mayRecharge: Bool = false) {
            self.code = code
            self.message = message
            self.retryable = retryable
            self.mayRecharge = mayRecharge
        }

        enum CodingKeys: String, CodingKey {
            case code, message, retryable
            case mayRecharge = "may_recharge"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = (try? container.decodeIfPresent(String.self, forKey: .code)) ?? "internal_error"
            message = (try? container.decodeIfPresent(String.self, forKey: .message)) ?? ""
            retryable = (try? container.decodeIfPresent(Bool.self, forKey: .retryable)) ?? false
            mayRecharge = (try? container.decodeIfPresent(Bool.self, forKey: .mayRecharge)) ?? false
        }
    }

    /// The finished audio file.
    struct Audio: Decodable, Sendable, Equatable {
        let format: String
        let sizeBytes: Int?
        let durationSeconds: Double?

        init(format: String = "mp3", sizeBytes: Int? = nil, durationSeconds: Double? = nil) {
            self.format = format
            self.sizeBytes = sizeBytes
            self.durationSeconds = durationSeconds
        }

        enum CodingKeys: String, CodingKey {
            case format
            case sizeBytes = "size_bytes"
            case durationSeconds = "duration_seconds"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            format = (try? container.decodeIfPresent(String.self, forKey: .format)) ?? "mp3"
            sizeBytes = try? container.decodeIfPresent(Int.self, forKey: .sizeBytes)
            durationSeconds = try? container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        }
    }

    /// What the podcast costs. Every amount is an estimate at list prices, except
    /// `providerReported`, which only the provider can give (and today never does).
    struct CostReport: Decodable, Sendable, Equatable {
        var currency = "USD"
        var priceKnown = true
        /// Reserved before the work starts: the most it can cost.
        var estimatedMax: Double?
        /// From the usage the provider reported × the list price.
        var usageBased: Double?
        /// The real charge, only if the provider reports it.
        var providerReported: Double?
        /// A provider call timed out: it may or may not have been billed.
        var uncertain = false

        init(currency: String = "USD", priceKnown: Bool = true, estimatedMax: Double? = nil,
             usageBased: Double? = nil, providerReported: Double? = nil, uncertain: Bool = false) {
            self.currency = currency
            self.priceKnown = priceKnown
            self.estimatedMax = estimatedMax
            self.usageBased = usageBased
            self.providerReported = providerReported
            self.uncertain = uncertain
        }

        enum CodingKeys: String, CodingKey {
            case currency, uncertain
            case priceKnown = "price_known"
            case estimatedMax = "estimated_max_usd"
            case usageBased = "usage_based_usd"
            case providerReported = "provider_reported_usd"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            currency = (try? container.decodeIfPresent(String.self, forKey: .currency)) ?? "USD"
            priceKnown = (try? container.decodeIfPresent(Bool.self, forKey: .priceKnown)) ?? true
            estimatedMax = try? container.decodeIfPresent(Double.self, forKey: .estimatedMax)
            usageBased = try? container.decodeIfPresent(Double.self, forKey: .usageBased)
            providerReported = try? container.decodeIfPresent(Double.self, forKey: .providerReported)
            uncertain = (try? container.decodeIfPresent(Bool.self, forKey: .uncertain)) ?? false
        }
    }

    /// How long the podcast came out compared with the length asked (`podcast.length`, contract v1.3).
    struct Length: Decodable, Sendable, Equatable {
        enum Verdict: String, Sendable {
            case pending
            /// 85–120 % of the length asked.
            case ok
            case short
            case long
        }

        var targetSeconds: Double?
        var actualSeconds: Double?
        /// actual / target.
        var ratio: Double?
        var verdict: Verdict?
        var targetWords: Double?
        var scriptWords: Double?
        var wordsPerMinute: Double?
        var measuredWordsPerMinute: Double?
        var sourceWords: Double?
        /// "script_short", "fast_speech", "slow_speech", "thin_sources".
        var reasons: [String] = []
        /// Why it is short or long, already in the profile language.
        var message: String?

        init(targetSeconds: Double? = nil, actualSeconds: Double? = nil, ratio: Double? = nil,
             verdict: Verdict? = nil, reasons: [String] = [], message: String? = nil) {
            self.targetSeconds = targetSeconds
            self.actualSeconds = actualSeconds
            self.ratio = ratio
            self.verdict = verdict
            self.reasons = reasons
            self.message = message
        }

        enum CodingKeys: String, CodingKey {
            case ratio, status, reasons, message
            case targetSeconds = "target_seconds"
            case actualSeconds = "actual_seconds"
            case targetWords = "target_words"
            case scriptWords = "script_words"
            case wordsPerMinute = "words_per_minute"
            case measuredWordsPerMinute = "measured_words_per_minute"
            case sourceWords = "source_words"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func number(_ key: CodingKeys) -> Double? { (try? container.decodeIfPresent(Double.self, forKey: key)) ?? nil }
            targetSeconds = number(.targetSeconds)
            actualSeconds = number(.actualSeconds)
            ratio = number(.ratio)
            verdict = ((try? container.decodeIfPresent(String.self, forKey: .status)) ?? nil).flatMap(Verdict.init(rawValue:))
            targetWords = number(.targetWords)
            scriptWords = number(.scriptWords)
            wordsPerMinute = number(.wordsPerMinute)
            measuredWordsPerMinute = number(.measuredWordsPerMinute)
            sourceWords = number(.sourceWords)
            reasons = ((try? container.decodeIfPresent([String].self, forKey: .reasons)) ?? nil) ?? []
            message = try? container.decodeIfPresent(String.self, forKey: .message)
        }
    }

    /// The voices sent to Google or Fish Audio for this podcast (`podcast.voices`, contract v1.3).
    struct Voices: Decodable, Sendable, Equatable {
        struct Role: Decodable, Sendable, Equatable {
            var role: String
            var name: String?
            var voiceID: String?
            /// e.g. "Clémence (Fish Official)".
            var label: String?
            /// The speaking direction sent with the text.
            var direction: String?

            init(role: String, name: String? = nil, voiceID: String? = nil, label: String? = nil, direction: String? = nil) {
                self.role = role
                self.name = name
                self.voiceID = voiceID
                self.label = label
                self.direction = direction
            }

            enum CodingKeys: String, CodingKey {
                case role, name, label, direction
                case voiceID = "voice_id"
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                role = ((try? container.decodeIfPresent(String.self, forKey: .role)) ?? nil) ?? ""
                name = try? container.decodeIfPresent(String.self, forKey: .name)
                voiceID = try? container.decodeIfPresent(String.self, forKey: .voiceID)
                label = try? container.decodeIfPresent(String.self, forKey: .label)
                direction = try? container.decodeIfPresent(String.self, forKey: .direction)
            }
        }

        var roles: [Role]
        /// Fish Audio speed (nil for Google).
        var speed: Double?

        init(roles: [Role], speed: Double? = nil) {
            self.roles = roles
            self.speed = speed
        }

        enum CodingKeys: String, CodingKey { case roles, speed }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            roles = ((try? container.decodeIfPresent([Role].self, forKey: .roles)) ?? nil) ?? []
            speed = try? container.decodeIfPresent(Double.self, forKey: .speed)
        }
    }

    let id: String
    let projectID: String?
    let projectName: String?
    let title: String
    let createdAt: Date?
    let completedAt: Date?
    let status: Status
    /// 0…1 while the server works on it.
    let progress: Double?
    let queuePosition: Int?
    let error: JobError?
    let provider: Provider
    let style: Style
    /// The length asked for.
    let minutes: Int
    let language: String?
    let linkCount: Int
    let sources: [SourceItem]
    let topicPrompt: String?
    let searchFallback: Bool
    let audio: Audio?
    let cost: CostReport?
    /// nil for podcasts made before contract v1.3.
    let length: Length?
    let voices: Voices?

    init(id: String, projectID: String? = nil, projectName: String? = nil, title: String,
         createdAt: Date? = nil, completedAt: Date? = nil, status: Status, progress: Double? = nil,
         queuePosition: Int? = nil, error: JobError? = nil, provider: Provider = .google,
         style: Style = .narrator, minutes: Int = 10, language: String? = nil, linkCount: Int = 0,
         sources: [SourceItem] = [],
         topicPrompt: String? = nil, searchFallback: Bool = false,
         audio: Audio? = nil, cost: CostReport? = nil, length: Length? = nil, voices: Voices? = nil) {
        self.id = id
        self.projectID = projectID
        self.projectName = projectName
        self.title = title
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.status = status
        self.progress = progress
        self.queuePosition = queuePosition
        self.error = error
        self.provider = provider
        self.style = style
        self.minutes = minutes
        self.language = language
        self.linkCount = linkCount
        self.sources = sources
        self.topicPrompt = topicPrompt
        self.searchFallback = searchFallback
        self.audio = audio
        self.cost = cost
        self.length = length
        self.voices = voices
    }

    var isWorking: Bool {
        switch status {
        case .queued, .writing, .recording, .assembling: true
        case .ready, .failed: false
        }
    }

    var canRetry: Bool { status == .failed && (error?.retryable ?? false) }

    /// "running" can't be deleted on the server (409 podcast_busy); "queued" is cancelled.
    var canDelete: Bool { !isWorking || status == .queued }

    // MARK: Decoding (lenient: missing fields get a default instead of failing)

    private struct Progress: Decodable {
        let percent: Double?
    }

    struct SourceItem: Decodable, Sendable, Equatable, Identifiable {
        let linkID: String?
        let sourceKind: String?
        let type: String?
        let title: String
        let url: String
        let videoID: String?
        let prompt: String?
        let searchFallback: Bool?

        var id: String { "\(url)|\(title)" }
        var isTopic: Bool { sourceKind == "topic" || type == "topic" }
        var isVideo: Bool {
            type == "video" || (videoID?.isEmpty == false) || url.isYouTubeURL
        }
        var linkURL: URL? { URL(string: url) }

        enum CodingKeys: String, CodingKey {
            case type, title, url, prompt
            case linkID = "link_id"
            case videoID = "video_id"
            case sourceKind = "source_kind"
            case searchFallback = "search_fallback"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            linkID = ServerID.single(c, .linkID)
            sourceKind = try? c.decodeIfPresent(String.self, forKey: .sourceKind)
            type = try? c.decodeIfPresent(String.self, forKey: .type)
            title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            url = ((try? c.decodeIfPresent(String.self, forKey: .url)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            videoID = try? c.decodeIfPresent(String.self, forKey: .videoID)
            prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
            searchFallback = try? c.decodeIfPresent(Bool.self, forKey: .searchFallback)
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, title, provider, style, language, status, stage, progress, error, audio, cost, sources, length, voices
        case projectID = "project_id"
        case projectName = "project_name"
        case minutes = "duration_minutes"
        case queuePosition = "queue_position"
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = ServerID.single(container, .id) ?? UUID().uuidString
        projectID = ServerID.single(container, .projectID)
        projectName = try? container.decodeIfPresent(String.self, forKey: .projectName)
        let rawTitle = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil
        title = rawTitle.flatMap { $0.isEmpty ? nil : $0 } ?? L("Podcast")
        createdAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .createdAt))
        completedAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .completedAt))
        let rawStatus = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? nil
        let stage = (try? container.decodeIfPresent(String.self, forKey: .stage)) ?? nil
        status = Self.status(rawStatus, stage: stage)
        let percent = (try? container.decodeIfPresent(Progress.self, forKey: .progress))??.percent
        progress = percent.map { min(max($0 / 100, 0), 1) }
        queuePosition = try? container.decodeIfPresent(Int.self, forKey: .queuePosition)
        error = try? container.decodeIfPresent(JobError.self, forKey: .error)
        let rawProvider = (try? container.decodeIfPresent(String.self, forKey: .provider)) ?? nil
        provider = rawProvider.flatMap(Provider.init(rawValue:)) ?? .google
        let rawStyle = (try? container.decodeIfPresent(String.self, forKey: .style)) ?? nil
        style = rawStyle.flatMap(Style.init(rawValue:)) ?? .narrator
        minutes = (try? container.decodeIfPresent(Int.self, forKey: .minutes)) ?? 10
        language = try? container.decodeIfPresent(String.self, forKey: .language)
        let decodedSources = (try? container.decodeIfPresent([SourceItem].self, forKey: .sources)) ?? []
        sources = decodedSources
        linkCount = decodedSources.count
        let topicSrc = decodedSources.first(where: { $0.isTopic })
        topicPrompt = (topicSrc?.prompt?.isEmpty == false ? topicSrc?.prompt : nil) ?? topicSrc?.title
        searchFallback = topicSrc?.searchFallback ?? false
        audio = try? container.decodeIfPresent(Audio.self, forKey: .audio)
        cost = try? container.decodeIfPresent(CostReport.self, forKey: .cost)
        length = try? container.decodeIfPresent(Length.self, forKey: .length)
        voices = try? container.decodeIfPresent(Voices.self, forKey: .voices)
    }

    /// The server's `status` + `stage` → what the screens show. Unknown values count as failed,
    /// so the app never polls forever.
    static func status(_ status: String?, stage: String?) -> Status {
        switch status {
        case "queued": return .queued
        case "done": return .ready
        case "running":
            switch stage {
            case "queued": return .queued
            case "audio": return .recording
            case "assembling", "done": return .assembling
            default: return .writing
            }
        default: return .failed
        }
    }
}

/// An amount in a currency, e.g. "$0.82" (or "0,82 $US" in French).
nonisolated enum Money {
    static func format(_ amount: Double, currency: String) -> String {
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency, locale: AppLanguage.current.locale)
        // Small amounts keep a third decimal, so "$0.004" doesn't show as "$0.00".
        return amount.formatted(amount < 0.1 ? style.precision(.fractionLength(2...3)) : style.precision(.fractionLength(2)))
    }
}

/// The texts about a podcast, kept apart so they can be tested.
nonisolated enum PodcastText {
    /// The most precise cost known. Estimates always say so; only the provider's own figure is "Cost".
    static func cost(_ podcast: Podcast) -> String {
        guard let cost = podcast.cost else { return L("Cost not reported") }
        if let reported = cost.providerReported {
            return L("Cost reported by \(podcast.provider.name): \(Money.format(reported, currency: cost.currency))")
        }
        if !cost.priceKnown {
            return L("Cost unknown: no price for this voice service")
        }
        if let usage = cost.usageBased {
            return L("Estimated cost from usage: \(Money.format(usage, currency: cost.currency))")
        }
        if let max = cost.estimatedMax {
            return L("Estimated cost: at most \(Money.format(max, currency: cost.currency))")
        }
        return L("Cost not reported")
    }

    /// Extra line under the cost, or nil.
    static func costNote(_ podcast: Podcast) -> String? {
        guard let cost = podcast.cost else { return nil }
        if cost.uncertain {
            return L("A request to \(podcast.provider.name) timed out: it may have been billed.")
        }
        if cost.providerReported == nil && (cost.usageBased != nil || cost.estimatedMax != nil) {
            return L("Estimate at list prices, not an invoice.")
        }
        return nil
    }

    /// "10 min · Two hosts · French · Google". Once the audio exists its length is shown by `lengthResult` instead.
    static func details(_ podcast: Podcast) -> String {
        var parts = [podcast.style.label]
        if let lang = podcast.language, !lang.isEmpty {
            parts.append(Podcast.SpokenLanguage.from(lang).label)
        }
        parts.append(podcast.provider.name)
        if lengthResult(podcast) == nil {
            parts.insert(L("\(podcast.minutes) min"), at: 0)
        }
        return parts.joined(separator: " · ")
    }

    /// The real length against the length asked.
    struct LengthResult: Equatable {
        let verdict: Podcast.Length.Verdict
        /// "2:04 of 5 min asked (41 %)".
        let text: String
        /// Why it is short or long (nil when it is about right).
        let explanation: String?
    }

    /// nil until the audio exists. Podcasts made before contract v1.3 are compared from their audio length
    /// with the server's limits (85–120 %), without an explanation.
    static func lengthResult(_ podcast: Podcast) -> LengthResult? {
        guard podcast.status == .ready else { return nil }
        let length = podcast.length
        guard let actual = length?.actualSeconds ?? podcast.audio?.durationSeconds, actual > 0 else { return nil }
        let target = length?.targetSeconds ?? Double(podcast.minutes * 60)
        guard target > 0 else { return nil }
        let ratio = length?.ratio ?? actual / target
        let verdict: Podcast.Length.Verdict
        if let server = length?.verdict, server != .pending {
            verdict = server
        } else {
            verdict = ratio < 0.85 ? .short : ratio > 1.2 ? .long : .ok
        }
        let asked = minutes(target)
        let percent = ratio.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.current.locale))
        let got = duration(actual)
        let text: String
        switch verdict {
        case .short: text = L("Shorter than asked: \(got) of \(asked) (\(percent))")
        case .long: text = L("Longer than asked: \(got) for \(asked) asked (\(percent))")
        default: text = L("\(got) of the \(asked) asked (\(percent))")
        }
        var explanation: String?
        if verdict == .short || verdict == .long {
            let message = length?.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !message.isEmpty {
                explanation = message
            } else {
                let reasons = (length?.reasons ?? []).compactMap(reason)
                explanation = reasons.isEmpty ? nil : reasons.joined(separator: " ")
            }
        }
        return LengthResult(verdict: verdict, text: text, explanation: explanation)
    }

    /// Used only when the server sends reasons without its own message.
    private static func reason(_ code: String) -> String? {
        switch code {
        case "script_short": L("The script came out shorter than planned.")
        case "fast_speech": L("The voice spoke faster than planned.")
        case "slow_speech": L("The voice spoke slower than planned.")
        case "thin_sources": L("The videos don't have enough material for this length.")
        default: nil
        }
    }

    /// "5 min", or "4.5 min" for an unusual target.
    private static func minutes(_ seconds: Double) -> String {
        let minutes = seconds / 60
        if minutes == minutes.rounded() { return L("\(Int(minutes)) min") }
        return L("\(minutes.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.current.locale))) min")
    }

    /// "Voice: Clémence (Fish Official)" or "Voices: Camille, Hugo" (nil for podcasts made before v1.3).
    static func voices(_ podcast: Podcast) -> String? {
        let names = (podcast.voices?.roles ?? []).compactMap { role -> String? in
            guard let name = [role.label, role.name, role.voiceID].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
            let direction = role.direction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return direction.isEmpty ? name : "\(name) (“\(direction)”)"
        }
        guard !names.isEmpty else { return nil }
        let list = names.joined(separator: ", ")
        var text = names.count == 1 ? L("Voice: \(list)") : L("Voices: \(list)")
        if let speed = podcast.voices?.speed, abs(speed - 1) > 0.001 {
            let value = speed.formatted(.number.precision(.fractionLength(0...2)).locale(AppLanguage.current.locale))
            text += " · " + L("speed \(value)×")
        }
        return text
    }

    static func status(_ podcast: Podcast) -> String {
        switch podcast.status {
        case .queued:
            if let position = podcast.queuePosition, position > 0 {
                return L("Waiting to start (number \(position) in line)…")
            }
            return L("Waiting to start…")
        case .writing: return L("Writing the script…")
        case .recording: return L("Recording the audio…")
        case .assembling: return L("Putting the audio together…")
        case .ready: return L("Ready")
        case .failed: return L("Failed")
        }
    }

    /// "Failed: Fish Audio didn't answer." with the server's message (already in the profile language).
    static func failure(_ podcast: Podcast) -> String {
        let message = podcast.error?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return L("Failed: \(message.isEmpty ? L("unknown error") : message)")
    }

    /// "12:05" or "1:02:05".
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}

// MARK: - Before creating

/// GET /api/podcasts/options: which voice services the server can use, and the shared budget.
nonisolated struct PodcastOptions: Decodable, Sendable, Equatable {
    struct ProviderInfo: Decodable, Sendable, Equatable {
        let id: String
        let available: Bool
        /// Why it isn't available (a code such as "provider_not_configured").
        let reason: String?

        init(id: String, available: Bool, reason: String? = nil) {
            self.id = id
            self.available = available
            self.reason = reason
        }

        enum CodingKeys: String, CodingKey { case id, available, reason }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
            available = (try? container.decodeIfPresent(Bool.self, forKey: .available)) ?? false
            reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        }
    }

    let providers: [ProviderInfo]
    let canGenerate: Bool
    let budget: PodcastBudget?
    let speeds: [Double]
    let topicSearchGrounded: Bool

    init(providers: [ProviderInfo], canGenerate: Bool = true, budget: PodcastBudget? = nil,
         speeds: [Double] = Podcast.speeds, topicSearchGrounded: Bool = false) {
        self.providers = providers
        self.canGenerate = canGenerate
        self.budget = budget
        self.speeds = speeds
        self.topicSearchGrounded = topicSearchGrounded
    }

    enum CodingKeys: String, CodingKey {
        case providers, budget, speeds
        case canGenerate = "can_generate"
        case topicSearchGrounded = "topic_search_grounded"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providers = (try? container.decodeIfPresent([ProviderInfo].self, forKey: .providers)) ?? []
        canGenerate = (try? container.decodeIfPresent(Bool.self, forKey: .canGenerate)) ?? true
        budget = try? container.decodeIfPresent(PodcastBudget.self, forKey: .budget)
        speeds = (try? container.decodeIfPresent([Double].self, forKey: .speeds)) ?? Podcast.speeds
        topicSearchGrounded = (try? container.decodeIfPresent(Bool.self, forKey: .topicSearchGrounded)) ?? false
    }

    /// nil when the server didn't say (then the button stays usable and the server decides).
    func info(_ provider: Podcast.Provider) -> ProviderInfo? {
        providers.first { $0.id == provider.rawValue }
    }
}

/// The monthly budget shared by everyone (estimates at list prices).
nonisolated struct PodcastBudget: Decodable, Sendable, Equatable {
    let capUSD: Double?
    let remainingUSD: Double?
    /// "Estimates at list prices, not an invoice", in the profile language.
    let note: String?

    init(capUSD: Double?, remainingUSD: Double?, note: String? = nil) {
        self.capUSD = capUSD
        self.remainingUSD = remainingUSD
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case note
        case capUSD = "cap_usd"
        case remainingUSD = "remaining_usd"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        capUSD = try? container.decodeIfPresent(Double.self, forKey: .capUSD)
        remainingUSD = try? container.decodeIfPresent(Double.self, forKey: .remainingUSD)
        note = try? container.decodeIfPresent(String.self, forKey: .note)
    }

    /// "Budget left this month: $43.10 of $50.00", or nil.
    var text: String? {
        guard let remaining = remainingUSD else { return nil }
        if let cap = capUSD {
            return L("Shared budget left this month: \(Money.format(remaining, currency: "USD")) of \(Money.format(cap, currency: "USD"))")
        }
        return L("Shared budget left this month: \(Money.format(remaining, currency: "USD"))")
    }
}

/// POST /api/podcasts/estimate: what the podcast would cost at most, and whether it can be made.
nonisolated struct PodcastEstimate: Decodable, Sendable, Equatable {
    let canGenerate: Bool
    let code: String?
    /// Why it can't be made, in the profile language.
    let message: String?
    let currency: String
    let priceKnown: Bool
    let estimatedMax: Double?
    let missingLinkIDs: [String]
    let budget: PodcastBudget?
    /// The planned script length (contract v1.3; nil from older servers).
    let length: Length?

    /// `estimate.length`: how many words the script should have, and whether the videos are enough.
    struct Length: Decodable, Sendable, Equatable {
        var targetWords: Double?
        var wordsPerMinute: Double?
        var sourceWords: Double?
        /// "thin_sources": the podcast will probably be shorter (a warning only).
        var warning: String?
        /// The warning in the profile language.
        var message: String?

        init(targetWords: Double? = nil, wordsPerMinute: Double? = nil, sourceWords: Double? = nil,
             warning: String? = nil, message: String? = nil) {
            self.targetWords = targetWords
            self.wordsPerMinute = wordsPerMinute
            self.sourceWords = sourceWords
            self.warning = warning
            self.message = message
        }

        enum CodingKeys: String, CodingKey {
            case warning, message
            case targetWords = "target_words"
            case wordsPerMinute = "words_per_minute"
            case sourceWords = "source_words"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func number(_ key: CodingKeys) -> Double? { (try? container.decodeIfPresent(Double.self, forKey: key)) ?? nil }
            targetWords = number(.targetWords)
            wordsPerMinute = number(.wordsPerMinute)
            sourceWords = number(.sourceWords)
            warning = try? container.decodeIfPresent(String.self, forKey: .warning)
            message = try? container.decodeIfPresent(String.self, forKey: .message)
        }
    }

    init(canGenerate: Bool, code: String? = nil, message: String? = nil, currency: String = "USD",
         priceKnown: Bool = true, estimatedMax: Double? = nil, missingLinkIDs: [String] = [],
         budget: PodcastBudget? = nil, length: Length? = nil) {
        self.canGenerate = canGenerate
        self.code = code
        self.message = message
        self.currency = currency
        self.priceKnown = priceKnown
        self.estimatedMax = estimatedMax
        self.missingLinkIDs = missingLinkIDs
        self.budget = budget
        self.length = length
    }

    private struct Cost: Decodable {
        let currency: String?
        let price_known: Bool?
        let estimated_max_usd: Double?
    }

    enum CodingKeys: String, CodingKey {
        case code, message, cost, budget, length
        case canGenerate = "can_generate"
        case missingLinkIDs = "missing_link_ids"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        canGenerate = (try? container.decodeIfPresent(Bool.self, forKey: .canGenerate)) ?? false
        code = try? container.decodeIfPresent(String.self, forKey: .code)
        message = try? container.decodeIfPresent(String.self, forKey: .message)
        let cost = (try? container.decodeIfPresent(Cost.self, forKey: .cost)) ?? nil
        currency = cost?.currency ?? "USD"
        priceKnown = cost?.price_known ?? true
        estimatedMax = cost?.estimated_max_usd
        missingLinkIDs = ServerID.list(container, .missingLinkIDs)
        budget = try? container.decodeIfPresent(PodcastBudget.self, forKey: .budget)
        length = try? container.decodeIfPresent(Length.self, forKey: .length)
    }

    /// "Script of about 850 words, read at about 170 words a minute." (nil from older servers).
    var plannedLengthText: String? {
        guard let words = length?.targetWords, words > 0 else { return nil }
        let count = Int(words.rounded())
        if let rate = length?.wordsPerMinute, rate > 0 {
            return L("Script of about \(count) words, read at about \(Int(rate.rounded())) words a minute.")
        }
        return L("Script of about \(count) words.")
    }

    /// Shown before creating when the podcast will probably come out shorter. Creating is still allowed.
    var lengthWarning: String? {
        guard let length, let warning = length.warning, !warning.isEmpty else { return nil }
        let message = length.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !message.isEmpty { return message }
        if warning == "thin_sources" {
            return L("The ticked videos don't have enough material for this length: the podcast will probably be shorter.")
        }
        return L("The podcast may come out shorter than asked.")
    }

    /// "This podcast will cost at most $0.82 (estimate at list prices)."
    var costText: String {
        if !priceKnown { return L("The price of this voice service is unknown.") }
        guard let max = estimatedMax else { return L("The server didn't give an estimate.") }
        return L("Estimated cost: at most \(Money.format(max, currency: currency)) (list prices, not an invoice).")
    }
}

/// What "Create podcast" sends (same body for the estimate).
nonisolated struct PodcastRequest: Encodable, Sendable, Equatable {
    let projectID: String?
    let linkIDs: [String]
    let provider: Podcast.Provider
    let style: Podcast.Style
    let minutes: Int
    let language: String
    let speed: Double?

    init(projectID: String?, linkIDs: [String], provider: Podcast.Provider, style: Podcast.Style,
         minutes: Int, language: String, speed: Double? = nil) {
        self.projectID = projectID
        self.linkIDs = linkIDs
        self.provider = provider
        self.style = style
        self.minutes = minutes
        self.language = language
        self.speed = speed
    }

    enum CodingKeys: String, CodingKey {
        case provider, style, language, speed
        case projectID = "project_id"
        case linkIDs = "link_ids"
        case minutes = "duration_minutes"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let projectID {
            try container.encode(JSONID(value: projectID), forKey: .projectID)
        }
        try container.encode(JSONID.list(linkIDs), forKey: .linkIDs)
        try container.encode(provider.rawValue, forKey: .provider)
        try container.encode(style.rawValue, forKey: .style)
        try container.encode(minutes, forKey: .minutes)
        try container.encode(language, forKey: .language)
        if let speed {
            try container.encode(speed, forKey: .speed)
        }
    }
}

/// Request body for on-the-fly topic podcasts (`/api/podcasts/topic` & `/estimate`).
nonisolated struct TopicPodcastRequest: Encodable, Sendable, Equatable {
    let topic: String
    let style: Podcast.Style
    let minutes: Int
    let language: String
    let speed: Double?

    enum CodingKeys: String, CodingKey {
        case topic, style, language, speed
        case minutes = "duration_minutes"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(topic, forKey: .topic)
        try container.encode(style.rawValue, forKey: .style)
        try container.encode(minutes, forKey: .minutes)
        try container.encode(language, forKey: .language)
        if let speed {
            try container.encode(speed, forKey: .speed)
        }
    }
}

nonisolated struct TopicPodcastEstimate: Decodable, Sendable, Equatable {
    let canGenerate: Bool
    let message: String?
    let searchGrounded: Bool
    let estimatedMaxUSD: Double?

    enum CodingKeys: String, CodingKey {
        case message, cost
        case canGenerate = "can_generate"
        case searchGrounded = "search_grounded"
    }

    private struct Cost: Decodable {
        let estimatedMaxUSD: Double?
        enum CodingKeys: String, CodingKey {
            case estimatedMaxUSD = "estimated_max_usd"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        canGenerate = (try? container.decodeIfPresent(Bool.self, forKey: .canGenerate)) ?? false
        message = try? container.decodeIfPresent(String.self, forKey: .message)
        searchGrounded = (try? container.decodeIfPresent(Bool.self, forKey: .searchGrounded)) ?? false
        estimatedMaxUSD = (try? container.decodeIfPresent(Cost.self, forKey: .cost))?.estimatedMaxUSD
    }
}

/// GET/PUT/DELETE /api/podcast-prompt (admins): how Gemini writes the podcast script.
nonisolated struct PodcastPrompt: Decodable, Sendable, Equatable {
    let instruction: String
    let defaultInstruction: String
    let isDefault: Bool
    let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case instruction
        case defaultInstruction = "default_instruction"
        case isDefault = "is_default"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        instruction = (try? container.decodeIfPresent(String.self, forKey: .instruction)) ?? ""
        defaultInstruction = (try? container.decodeIfPresent(String.self, forKey: .defaultInstruction)) ?? ""
        isDefault = (try? container.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? false
        updatedAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .updatedAt))
    }
}
