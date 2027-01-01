import Foundation

/// The podcast endpoints (podcast contract v1). Only the main app makes podcasts.
extension LinksAPI {
    static func podcastOptions() async throws -> PodcastOptions {
        try decode(await send("GET", "/api/podcasts/options"))
    }

    static func estimatePodcast(_ request: PodcastRequest) async throws -> PodcastEstimate {
        try decode(await send("POST", "/api/podcasts/estimate", body: request))
    }

    /// 202: the podcast is queued and made in the background.
    static func createPodcast(_ request: PodcastRequest) async throws -> Podcast {
        try decode(await send("POST", "/api/podcasts", body: request))
    }

    static func estimateTopicPodcast(_ request: TopicPodcastRequest) async throws -> TopicPodcastEstimate {
        try decode(await send("POST", "/api/podcasts/topic/estimate", body: request))
    }

    static func createTopicPodcast(_ request: TopicPodcastRequest) async throws -> Podcast {
        try decode(await send("POST", "/api/podcasts/topic", body: request))
    }

    static func podcasts() async throws -> [Podcast] {
        try decode(await send("GET", "/api/podcasts"))
    }

    static func podcast(id: String) async throws -> Podcast {
        try decode(await send("GET", "/api/podcasts/\(escaped(id))"))
    }

    /// Resumes a failed podcast from its saved work. Throws `needsConfirmation` when the failed step
    /// may be billed again and `acceptPossibleRecharge` is false.
    static func retryPodcast(id: String, acceptPossibleRecharge: Bool) async throws -> Podcast {
        try decode(await send("POST", "/api/podcasts/\(escaped(id))/retry",
                              body: ["accept_possible_recharge": acceptPossibleRecharge]))
    }

    static func deletePodcast(id: String) async throws {
        _ = try await send("DELETE", "/api/podcasts/\(escaped(id))")
    }

    /// The MP3, with the sign-in token (no signed link is kept on the iPhone).
    static func podcastAudioRequest(id: String) throws -> URLRequest {
        var request = try makeRequest("GET", "/api/podcasts/\(escaped(id))/audio")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120
        return request
    }

    // MARK: Admin

    static func podcastPrompt() async throws -> PodcastPrompt {
        try decode(await send("GET", "/api/podcast-prompt"))
    }

    static func updatePodcastPrompt(_ instruction: String) async throws -> PodcastPrompt {
        try decode(await send("PUT", "/api/podcast-prompt", body: ["instruction": instruction]))
    }

    static func resetPodcastPrompt() async throws -> PodcastPrompt {
        try decode(await send("DELETE", "/api/podcast-prompt"))
    }
}
