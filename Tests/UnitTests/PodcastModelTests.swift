import XCTest
@testable import MyTestApp

/// Decoding, status and cost texts of the podcast contract (podcast-api-contract.md v1).
final class PodcastModelTests: XCTestCase {
    private var savedLanguage: AppLanguage!

    override func setUp() {
        savedLanguage = AppLanguage.current
        AppLanguage.current = .english
    }

    override func tearDown() {
        AppLanguage.current = savedLanguage
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func podcast(cost: Podcast.CostReport?, provider: Podcast.Provider = .fish) -> Podcast {
        Podcast(id: "1", title: "Podcast", status: .ready, provider: provider, cost: cost)
    }

    func testDecodesFinishedPodcast() throws {
        let podcast = try decode(Podcast.self, """
        {"id": 42, "title": "Podcast – Climate talks", "project_id": 3, "project_name": "Climate talks",
         "provider": "google", "model": "gemini-3.8-flash-tts", "style": "two_hosts", "duration_minutes": 15,
         "language": "fr", "status": "done", "stage": "done",
         "progress": {"percent": 100, "completed_chunks": 6, "total_chunks": 6}, "queue_position": null,
         "error": null, "created_at": "2026-12-11T10:30:00Z", "updated_at": "2026-12-11T10:34:00Z",
         "completed_at": "2026-12-11T10:34:00Z",
         "audio": {"format": "mp3", "content_type": "audio/mpeg", "size_bytes": 14400000, "duration_seconds": 902.4},
         "cost": {"currency": "USD", "price_known": true, "estimated_max_usd": 1.2, "usage_based_usd": 0.84,
                  "provider_reported_usd": null, "charged_to_budget_usd": 0.84, "uncertain": false},
         "sources": [{"link_id": 7, "title": "A", "url": "https://youtu.be/a", "used": ["analysis"], "truncated": false},
                     {"link_id": 8, "title": "B", "url": "https://youtu.be/b", "used": ["transcript"], "truncated": true}],
         "missing_sources": []}
        """)
        XCTAssertEqual(podcast.id, "42")
        XCTAssertEqual(podcast.projectID, "3")
        XCTAssertEqual(podcast.status, .ready)
        XCTAssertEqual(podcast.style, .twoHosts)
        XCTAssertEqual(podcast.minutes, 15)
        XCTAssertEqual(podcast.linkCount, 2)
        XCTAssertEqual(podcast.progress ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(podcast.audio?.durationSeconds, 902.4)
        XCTAssertEqual(podcast.cost?.usageBased, 0.84)
        XCTAssertNil(podcast.cost?.providerReported)
        XCTAssertNotNil(podcast.completedAt)
        XCTAssertEqual(PodcastText.details(podcast), "15:02 · Two hosts · Google")
    }

    func testMinimalPodcastDecodesLeniently() throws {
        let podcast = try decode(Podcast.self, #"{"id": 5, "status": "queued", "future_field": {"x": 1}}"#)
        XCTAssertEqual(podcast.status, .queued)
        XCTAssertEqual(podcast.provider, .google)
        XCTAssertNil(podcast.cost)
        XCTAssertEqual(PodcastText.cost(podcast), "Cost not reported")
    }

    func testStatusAndStage() {
        XCTAssertEqual(Podcast.status("queued", stage: "queued"), .queued)
        XCTAssertEqual(Podcast.status("running", stage: "queued"), .queued)
        XCTAssertEqual(Podcast.status("running", stage: "script"), .writing)
        XCTAssertEqual(Podcast.status("running", stage: "audio"), .recording)
        XCTAssertEqual(Podcast.status("running", stage: "assembling"), .assembling)
        XCTAssertEqual(Podcast.status("done", stage: "done"), .ready)
        XCTAssertEqual(Podcast.status("error", stage: "audio"), .failed)
        XCTAssertEqual(Podcast.status("something_new", stage: nil), .failed)
    }

    func testRetryAndDeleteRules() throws {
        let failed = try decode(Podcast.self, """
        {"id": 9, "status": "error", "stage": "audio",
         "error": {"code": "provider_timeout", "message": "Google didn't answer in time.", "retryable": true, "may_recharge": true}}
        """)
        XCTAssertTrue(failed.canRetry)
        XCTAssertTrue(failed.canDelete)
        XCTAssertEqual(failed.error?.mayRecharge, true)
        XCTAssertEqual(PodcastText.failure(failed), "Failed: Google didn't answer in time.")

        let final = Podcast(id: "2", title: "P", status: .failed,
                            error: .init(code: "budget_exhausted", message: "No budget", retryable: false))
        XCTAssertFalse(final.canRetry)

        XCTAssertTrue(Podcast(id: "3", title: "P", status: .queued).canDelete)
        XCTAssertFalse(Podcast(id: "4", title: "P", status: .recording).canDelete)
        XCTAssertTrue(Podcast(id: "4", title: "P", status: .recording).isWorking)
    }

    /// Only the provider's own figure may be called a cost; everything else says "Estimated".
    func testCostLabelsNeverPresentEstimatesAsActual() {
        let estimates: [Podcast.CostReport] = [
            .init(estimatedMax: 1.2),
            .init(estimatedMax: 1.2, usageBased: 0.84),
        ]
        for cost in estimates {
            let text = PodcastText.cost(podcast(cost: cost))
            XCTAssertTrue(text.hasPrefix("Estimated cost"), text)
            XCTAssertFalse(text.contains("reported"), text)
            XCTAssertEqual(PodcastText.costNote(podcast(cost: cost)), "Estimate at list prices, not an invoice.")
        }
        XCTAssertEqual(PodcastText.cost(podcast(cost: .init(estimatedMax: 1.2, usageBased: 0.84))),
                       "Estimated cost from usage: $0.84")

        let reported = podcast(cost: .init(estimatedMax: 1.2, usageBased: 0.84, providerReported: 0.79))
        XCTAssertEqual(PodcastText.cost(reported), "Cost reported by Fish Audio: $0.79")
        XCTAssertNil(PodcastText.costNote(reported))

        XCTAssertEqual(PodcastText.cost(podcast(cost: .init(priceKnown: false))),
                       "Cost unknown: no price for this voice service")
        XCTAssertEqual(PodcastText.costNote(podcast(cost: .init(estimatedMax: 0.5, uncertain: true), provider: .google)),
                       "A request to Google timed out: it may have been billed.")
    }

    func testSmallAmountsKeepThreeDecimals() {
        XCTAssertEqual(Money.format(0.004, currency: "USD"), "$0.004")
        XCTAssertEqual(Money.format(12.5, currency: "USD"), "$12.50")
    }

    func testRequestEncodesContractFields() throws {
        let request = PodcastRequest(projectID: "3", linkIDs: ["7", "8"], provider: .fish, style: .twoHosts,
                                     minutes: 20, language: "fr")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(object["project_id"] as? Int, 3)
        XCTAssertEqual(object["link_ids"] as? [Int], [7, 8])
        XCTAssertEqual(object["provider"] as? String, "fish")
        XCTAssertEqual(object["style"] as? String, "two_hosts")
        XCTAssertEqual(object["duration_minutes"] as? Int, 20)
        XCTAssertEqual(object["language"] as? String, "fr")
    }

    func testEstimateWithMissingSources() throws {
        let estimate = try decode(PodcastEstimate.self, """
        {"can_generate": false, "code": "missing_sources", "message": "Some videos have neither an analysis nor a transcript.",
         "cost": {"currency": "USD", "price_known": true, "estimated_max_usd": 0.82},
         "missing_link_ids": [8], "budget": {"cap_usd": 50, "remaining_usd": 43.6, "note": "Estimates at list prices, not an invoice."}}
        """)
        XCTAssertFalse(estimate.canGenerate)
        XCTAssertEqual(estimate.code, "missing_sources")
        XCTAssertEqual(estimate.missingLinkIDs, ["8"])
        XCTAssertEqual(estimate.costText, "Estimated cost: at most $0.82 (list prices, not an invoice).")
        XCTAssertEqual(estimate.budget?.text, "Shared budget left this month: $43.60 of $50.00")
    }

    func testOptionsTellWhichProvidersWork() throws {
        let options = try decode(PodcastOptions.self, """
        {"providers": [{"id": "google", "available": true, "reason": null},
                       {"id": "fish", "available": false, "reason": "Fish Audio isn't set up on the server."}],
         "can_generate": true, "budget": null}
        """)
        XCTAssertEqual(options.info(.google)?.available, true)
        XCTAssertEqual(options.info(.fish)?.available, false)
        XCTAssertEqual(options.info(.fish)?.reason, "Fish Audio isn't set up on the server.")
    }

    func testFrenchTexts() {
        AppLanguage.current = .french
        XCTAssertEqual(PodcastText.status(Podcast(id: "1", title: "P", status: .recording)), "Enregistrement de l’audio…")
        let text = PodcastText.cost(podcast(cost: .init(estimatedMax: 1.2)))
        XCTAssertTrue(text.hasPrefix("Coût estimé"), text)
        XCTAssertEqual(Podcast.Style.twoHosts.label, "Deux animateurs")
    }
}
