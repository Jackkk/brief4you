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
    let audio: Audio?
    let cost: CostReport?

    init(id: String, projectID: String? = nil, projectName: String? = nil, title: String,
         createdAt: Date? = nil, completedAt: Date? = nil, status: Status, progress: Double? = nil,
         queuePosition: Int? = nil, error: JobError? = nil, provider: Provider = .google,
         style: Style = .narrator, minutes: Int = 10, language: String? = nil, linkCount: Int = 0,
         audio: Audio? = nil, cost: CostReport? = nil) {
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
        self.audio = audio
        self.cost = cost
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

    private struct Source: Decodable {}

    enum CodingKeys: String, CodingKey {
        case id, title, provider, style, language, status, stage, progress, error, audio, cost, sources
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
        linkCount = ((try? container.decodeIfPresent([Source].self, forKey: .sources)) ?? nil)?.count ?? 0
        audio = try? container.decodeIfPresent(Audio.self, forKey: .audio)
        cost = try? container.decodeIfPresent(CostReport.self, forKey: .cost)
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

    /// "10 min · Two hosts · Google".
    static func details(_ podcast: Podcast) -> String {
        let length: String
        if let seconds = podcast.audio?.durationSeconds, seconds > 0 {
            length = duration(seconds)
        } else {
            length = L("\(podcast.minutes) min")
        }
        return [length, podcast.style.label, podcast.provider.name].joined(separator: " · ")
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

    init(providers: [ProviderInfo], canGenerate: Bool = true, budget: PodcastBudget? = nil) {
        self.providers = providers
        self.canGenerate = canGenerate
        self.budget = budget
    }

    enum CodingKeys: String, CodingKey {
        case providers, budget
        case canGenerate = "can_generate"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providers = (try? container.decodeIfPresent([ProviderInfo].self, forKey: .providers)) ?? []
        canGenerate = (try? container.decodeIfPresent(Bool.self, forKey: .canGenerate)) ?? true
        budget = try? container.decodeIfPresent(PodcastBudget.self, forKey: .budget)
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

    init(canGenerate: Bool, code: String? = nil, message: String? = nil, currency: String = "USD",
         priceKnown: Bool = true, estimatedMax: Double? = nil, missingLinkIDs: [String] = [],
         budget: PodcastBudget? = nil) {
        self.canGenerate = canGenerate
        self.code = code
        self.message = message
        self.currency = currency
        self.priceKnown = priceKnown
        self.estimatedMax = estimatedMax
        self.missingLinkIDs = missingLinkIDs
        self.budget = budget
    }

    private struct Cost: Decodable {
        let currency: String?
        let price_known: Bool?
        let estimated_max_usd: Double?
    }

    enum CodingKeys: String, CodingKey {
        case code, message, cost, budget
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
    let projectID: String
    let linkIDs: [String]
    let provider: Podcast.Provider
    let style: Podcast.Style
    let minutes: Int
    let language: String

    enum CodingKeys: String, CodingKey {
        case provider, style, language
        case projectID = "project_id"
        case linkIDs = "link_ids"
        case minutes = "duration_minutes"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(JSONID(value: projectID), forKey: .projectID)
        try container.encode(JSONID.list(linkIDs), forKey: .linkIDs)
        try container.encode(provider.rawValue, forKey: .provider)
        try container.encode(style.rawValue, forKey: .style)
        try container.encode(minutes, forKey: .minutes)
        try container.encode(language, forKey: .language)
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
