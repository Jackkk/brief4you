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
        XCTAssertEqual(PodcastText.details(podcast), "Two hosts · Google")
        // Made before contract v1.3 (no `length`): compared from the audio itself, no explanation.
        let length = PodcastText.lengthResult(podcast)
        XCTAssertEqual(length?.verdict, .ok)
        XCTAssertEqual(length?.text, "15:02 of the 15 min asked (100%)")
        XCTAssertNil(length?.explanation)
        XCTAssertNil(PodcastText.voices(podcast))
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

    // MARK: - v1.3 length and voices

    private let shortPodcast = """
    {"id": 61, "status": "done", "stage": "done", "provider": "fish", "style": "two_hosts", "duration_minutes": 5,
     "language": "fr", "audio": {"duration_seconds": 125.2},
     "length": {"target_seconds": 300, "actual_seconds": 124.6, "ratio": 0.415, "status": "short",
                "target_words": 850, "script_words": 360, "words_per_minute": 170, "measured_words_per_minute": 173,
                "source_words": 400, "expansion": "failed", "reasons": ["thin_sources", "script_short"],
                "message": "Sources were too thin for 5 minutes without inventing content."},
     "voices": {"provider": "fish", "language": "fr", "speed": 1.1,
                "roles": [{"role": "A", "name": "Host A", "voice_id": "bdfb", "label": "Clémence (Fish Official)",
                           "direction": "calme"},
                          {"role": "B", "name": "Host B", "voice_id": "a9b8", "label": "Thomas (Fish Official)",
                           "direction": ""}]}}
    """

    func testShortPodcastUsesTheServersMeasureAndMessage() throws {
        let podcast = try decode(Podcast.self, shortPodcast)
        XCTAssertEqual(podcast.length?.verdict, .short)
        XCTAssertEqual(podcast.length?.reasons, ["thin_sources", "script_short"])
        let length = PodcastText.lengthResult(podcast)
        XCTAssertEqual(length?.verdict, .short)
        // actual_seconds wins over the audio length, ratio comes from the server.
        XCTAssertEqual(length?.text, "Shorter than asked: 2:05 of 5 min (42%)")
        XCTAssertEqual(length?.explanation, "Sources were too thin for 5 minutes without inventing content.")
        XCTAssertEqual(PodcastText.voices(podcast),
                       "Voices: Clémence (Fish Official) (“calme”), Thomas (Fish Official) · speed 1.1×")
    }

    func testReasonsAreExplainedWhenTheServerSendsNoMessage() {
        let podcast = Podcast(id: "1", title: "P", status: .ready, provider: .google, minutes: 10,
                              length: .init(targetSeconds: 600, actualSeconds: 780, ratio: 1.3, verdict: .long,
                                            reasons: ["slow_speech", "unknown_reason"], message: nil))
        let length = PodcastText.lengthResult(podcast)
        XCTAssertEqual(length?.text, "Longer than asked: 13:00 for 10 min asked (130%)")
        XCTAssertEqual(length?.explanation, "The voice spoke slower than planned.")

        AppLanguage.current = .french
        let french = PodcastText.lengthResult(podcast)
        XCTAssertTrue(french?.text.hasPrefix("Plus long que demandé : 13:00 pour 10 min demandées") == true, french?.text ?? "")
        XCTAssertEqual(french?.explanation, "La voix a parlé plus lentement que prévu.")
    }

    func testLengthIsHiddenUntilReadyAndPendingIsComputed() {
        func podcast(_ status: Podcast.Status, actual: Double?) -> Podcast {
            Podcast(id: "1", title: "P", status: status, provider: .google, minutes: 5,
                    length: .init(targetSeconds: 300, actualSeconds: actual, ratio: nil, verdict: .pending,
                                  reasons: [], message: nil))
        }
        let working = podcast(.recording, actual: nil)
        XCTAssertNil(PodcastText.lengthResult(working))
        XCTAssertEqual(PodcastText.details(working), "5 min · One narrator · Google")

        // Ready but the server still says pending: decided here with the same 85–120 % limits.
        XCTAssertEqual(PodcastText.lengthResult(podcast(.ready, actual: 240))?.verdict, .short)
        XCTAssertEqual(PodcastText.lengthResult(podcast(.ready, actual: 260))?.verdict, .ok)
        XCTAssertEqual(PodcastText.lengthResult(podcast(.ready, actual: 370))?.verdict, .long)
    }

    func testEstimateLengthPlanAndWarning() throws {
        let thin = try decode(PodcastEstimate.self, """
        {"can_generate": true, "cost": {"estimated_max_usd": 0.5},
         "length": {"target_words": 1750, "words_per_minute": 175, "source_words": 250, "warning": "thin_sources", "message": null}}
        """)
        XCTAssertTrue(thin.canGenerate, "a thin-sources warning never blocks creating")
        XCTAssertEqual(thin.plannedLengthText, "Script of about 1,750 words, read at about 175 words a minute.")
        XCTAssertEqual(thin.lengthWarning,
                       "The ticked videos don't have enough material for this length: the podcast will probably be shorter.")

        let withMessage = try decode(PodcastEstimate.self, """
        {"can_generate": true, "length": {"target_words": 850, "warning": "thin_sources", "message": "Sources courtes."}}
        """)
        XCTAssertEqual(withMessage.lengthWarning, "Sources courtes.")
        XCTAssertEqual(withMessage.plannedLengthText, "Script of about 850 words.")

        let old = try decode(PodcastEstimate.self, #"{"can_generate": true, "cost": {"estimated_max_usd": 0.5}}"#)
        XCTAssertNil(old.plannedLengthText)
        XCTAssertNil(old.lengthWarning)
    }

    // MARK: - v1.3 admin voice settings

    private let voiceSettings = """
    {"settings": {"fish": {"fr": {"roles": {"narrator": {"voice_id": "c1", "label": "Clémence", "style": "calme"},
                                            "B": {"voice_id": "t1", "label": "Thomas", "style": ""},
                                            "A": {"voice_id": "c1", "label": "Clémence", "style": "enjouée"}},
                                  "speed": 1.0}},
                  "google": {"en": {"roles": {"narrator": {"voice_id": "Kore", "label": "Kore", "style": "Warm."}},
                                    "speed": null}}},
     "defaults": {"fish": {"fr": {"roles": {"narrator": {"voice_id": "c1", "label": "Clémence", "style": "calme"},
                                            "A": {"voice_id": "c1", "label": "Clémence", "style": "enjouée"},
                                            "B": {"voice_id": "t1", "label": "Thomas", "style": ""}},
                                  "speed": 1.0}},
                  "google": {"en": {"roles": {"narrator": {"voice_id": "Puck", "label": "Puck", "style": ""}}}}},
     "updated_at": "2026-12-11T10:00:00Z",
     "previews": {"fish": {"fr": {"two_hosts": {"per_line": {"A": {"text": "[enjouée] {script text}"}}},
                                  "narrator": {"reference_id": "c1", "text": "[calme] {script text}",
                                               "prosody": {"speed": 1}}}}},
     "rates": {"fish": {"fr": {"narrator": 180, "two_hosts": 185.4}}},
     "notes": {"general": "Accents come from voices.", "fish": ["Speed is prosody.speed."], "google": ["Other"]}}
    """

    // Captured from the real backend (links-app 89219b8, free fake providers): a 10 min Fish podcast in French.
    private let realPodcast = #"""
{"id": 1, "title": "Episode one", "project_id": 1, "project_name": "EV research", "provider": "fish", "model": "s3-pro", "style": "two_hosts", "duration_minutes": 10, "language": "fr", "status": "done", "stage": "done", "progress": {"percent": 100, "completed_chunks": 3, "total_chunks": 3}, "queue_position": null, "error": null, "created_at": "2026-12-17T22:47:09Z", "updated_at": "2026-12-17T22:47:10Z", "completed_at": "2026-12-17T22:47:10Z", "audio": {"format": "mp3", "content_type": "audio/mpeg", "size_bytes": 33984, "duration_seconds": 4.1}, "cost": {"currency": "USD", "price_known": true, "estimated_max_usd": 0.1889, "usage_based_usd": 0.1889, "provider_reported_usd": null, "charged_to_budget_usd": 0.1889, "uncertain": false}, "sources": [{"link_id": 1, "title": "Fake video title", "url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "used": ["analysis", "transcript"], "truncated": false}, {"link_id": 2, "title": "Fake video title", "url": "https://youtu.be/9hE5-98ZeCg", "used": ["analysis", "transcript"], "truncated": false}], "missing_sources": [], "length": {"target_seconds": 600, "actual_seconds": 4.1, "ratio": 0.01, "status": "short", "target_words": 1850, "script_words": 2400, "words_per_minute": 185, "measured_words_per_minute": 35122, "source_words": 38, "expansion": "not_needed", "reasons": ["fast_speech", "thin_sources"], "message": "Plus court que demandé (1 % de la cible) : la voix a parlé plus vite que prévu, les sources étaient trop courtes pour atteindre cette durée sans inventer."}, "voices": {"provider": "fish", "language": "fr", "speed": 1.0, "roles": [{"role": "A", "name": "Camille", "voice_id": "bdfbdcb27253419ba7e0746af7a154f8", "label": "Clémence (Fish Official, French)", "direction": ""}, {"role": "B", "name": "Hugo", "voice_id": "525318fedcca4948acb906f2f3a9af0d", "label": "Mathieu (Fish Official, French)", "direction": ""}]}}
"""#

    private let realEstimate = #"""
{"can_generate": true, "code": null, "message": null, "cost": {"currency": "USD", "price_known": true, "estimated_max_usd": 0.4079, "script_usd": 0.0904, "audio_usd": 0.3175}, "sources": [{"link_id": 1, "title": "Fake video title", "has_analysis": true, "has_transcript": true, "usable": true}, {"link_id": 2, "title": "Fake video title", "has_analysis": true, "has_transcript": true, "usable": true}], "missing_link_ids": [], "budget": {"month": "2026-12", "cap_usd": 50.0, "spent_usd": 0.0, "reserved_usd": 0.0, "remaining_usd": 50.0, "note": "Estimations de l'app aux prix publics, pas une facture. Réglez aussi des alertes budget chez Google et Fish Audio."}, "length": {"target_words": 1850, "words_per_minute": 185, "source_words": 38, "warning": "thin_sources", "message": "Les vidéos choisies fournissent environ 38 mots de matière pour un script d'environ 1850 mots. Rien n'est inventé : l'épisode sera probablement plus court que demandé."}, "voices": {"provider": "fish", "language": "fr", "speed": 1.0, "roles": [{"role": "A", "name": "Camille", "voice_id": "bdfbdcb27253419ba7e0746af7a154f8", "label": "Clémence (Fish Official, French)", "direction": ""}, {"role": "B", "name": "Hugo", "voice_id": "525318fedcca4948acb906f2f3a9af0d", "label": "Mathieu (Fish Official, French)", "direction": ""}]}}
"""#

    // The PUT answer of the real backend when the service can't confirm a new voice.
    private let realSaveAnswer = #"""
{"settings": {"fish": {"fr": {"roles": {"narrator": {"voice_id": "bdfbdcb27253419ba7e0746af7a154f8", "label": "Clémence", "style": "accent parisien"}, "A": {"voice_id": "newvoice123", "label": "Thomas", "style": "enjouée, accent parisien"}, "B": {"voice_id": "525318fedcca4948acb906f2f3a9af0d", "label": "Mathieu", "style": ""}}, "speed": 1.1}}}, "defaults": {}, "updated_at": "2026-12-17T22:46:28Z", "previews": {}, "rates": {"fish": {"fr": {"narrator": 187, "two_hosts": 204}}}, "notes": {"fish": "Fish Audio receives: the voice id of each speaker."}, "warnings": ["Enregistré, mais Fish Audio n'a pas pu être joint pour vérifier l'identifiant de voix."]}
"""#

    func testRealBackendPayloadsDecode() throws {
        let podcast = try decode(Podcast.self, realPodcast)
        XCTAssertEqual(podcast.status, .ready)
        XCTAssertEqual(podcast.length?.verdict, .short)
        XCTAssertEqual(podcast.length?.reasons, ["fast_speech", "thin_sources"])
        let length = try XCTUnwrap(PodcastText.lengthResult(podcast))
        XCTAssertTrue(length.text.hasPrefix("Shorter than asked: 0:04 of 10 min"), length.text)
        XCTAssertEqual(length.explanation, podcast.length?.message, "the server's sentence is shown as is")
        XCTAssertEqual(PodcastText.voices(podcast),
                       "Voices: Clémence (Fish Official, French), Mathieu (Fish Official, French)")

        let estimate = try decode(PodcastEstimate.self, realEstimate)
        XCTAssertTrue(estimate.canGenerate)
        XCTAssertEqual(estimate.plannedLengthText, "Script of about 1,850 words, read at about 185 words a minute.")
        XCTAssertTrue(estimate.lengthWarning?.hasPrefix("Les vidéos choisies fournissent environ 38 mots") == true)

        let saved = try decode(PodcastVoiceSettings.self, realSaveAnswer)
        XCTAssertEqual(saved.current(.fish, "fr")?.roles["A"]?.style, "enjouée, accent parisien")
        XCTAssertEqual(saved.current(.fish, "fr")?.speed, 1.1)
        XCTAssertNil(saved.isDefault(.fish, "fr"), "no defaults sent: unknown, not 'changed'")
        XCTAssertEqual(saved.warnings.count, 1)
        XCTAssertEqual(saved.notes(.fish, "fr"), ["Fish Audio receives: the voice id of each speaker."])
    }

    func testVoiceSettingsDecodeWithPreviewsRatesAndNotes() throws {
        let settings = try decode(PodcastVoiceSettings.self, voiceSettings)
        let fish = try XCTUnwrap(settings.current(.fish, "fr"))
        XCTAssertEqual(fish.orderedRoles, ["narrator", "A", "B"])
        XCTAssertEqual(fish.roles["A"]?.style, "enjouée")
        XCTAssertEqual(fish.speed, 1.0)
        XCTAssertEqual(settings.isDefault(.fish, "fr"), true)
        XCTAssertEqual(settings.isDefault(.google, "en"), false)
        XCTAssertNil(settings.isDefault(.google, "fr"), "no defaults sent: unknown, not 'customised'")
        XCTAssertNil(settings.current(.google, "en")?.speed)

        let previews = settings.previews(.fish, "fr")
        XCTAssertEqual(previews.map(\.style), ["narrator", "two_hosts"], "one narrator first")
        XCTAssertTrue(previews[0].text.contains(#""text" : "[calme] {script text}""#), previews[0].text)
        XCTAssertTrue(previews[0].text.contains(#""speed" : 1"#), "whole numbers stay whole: \(previews[0].text)")
        XCTAssertEqual(settings.rate(.fish, "fr", .twoHosts), 185.4)
        XCTAssertNil(settings.rate(.google, "en", .narrator))
        XCTAssertEqual(settings.notes(.fish, "fr"), ["Accents come from voices.", "Speed is prosody.speed."])
        XCTAssertEqual(settings.notes(.google, "en"), ["Accents come from voices.", "Other"])

        let flat = try decode(PodcastVoiceSettings.self, #"{"settings": {}, "notes": ["One", "Two"]}"#)
        XCTAssertEqual(flat.notes(.google, "en"), ["One", "Two"])
    }

    func testVoiceSettingsEncodeOnlyWhatTheContractNames() throws {
        let google = TTSLanguageSettings(roles: ["narrator": TTSRole(voiceID: "Kore", label: "Kore", style: "Warm.")])
        let fish = TTSLanguageSettings(roles: ["A": TTSRole(voiceID: "c1", label: "Clémence", style: "")], speed: 1.15)
        let body: PodcastVoiceSettings.Table = ["google": ["en": google], "fish": ["fr": fish]]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(body), as: UTF8.self)
        XCTAssertEqual(json, #"{"fish":{"fr":{"roles":{"A":{"label":"Clémence","style":"","voice_id":"c1"}},"speed":1.15}},"#
                       + #""google":{"en":{"roles":{"narrator":{"label":"Kore","style":"Warm.","voice_id":"Kore"}}}}}"#,
                       "Google gets no speed")
    }

    @MainActor
    func testVoiceEditsAreKeptPerServiceAndLanguageUntilSaved() throws {
        let model = PodcastVoicesModel()
        model.provider = .fish
        model.language = "fr"
        XCTAssertNil(model.draft, "nothing before loading")
        // Loading is a network call; give the model the decoded answer directly.
        model.apply(try decode(PodcastVoiceSettings.self, voiceSettings))
        XCTAssertFalse(model.hasChanges)

        model.setVoice(ProviderVoice(id: "t1", name: "Thomas"), for: "A")
        model.update { $0.speed = 0.9 }
        XCTAssertEqual(model.draft?.roles["A"]?.voiceID, "t1")
        XCTAssertEqual(model.draft?.roles["A"]?.label, "Thomas")
        XCTAssertEqual(model.draft?.roles["A"]?.style, "enjouée", "changing the voice keeps the direction")

        model.provider = .google
        model.language = "en"
        XCTAssertEqual(model.draft?.roles["narrator"]?.voiceID, "Kore", "other pairs show what is saved")
        XCTAssertEqual(Array(model.changes.keys), ["fish"])
        XCTAssertEqual(model.changes["fish"]?["fr"]?.speed, 0.9)

        // Setting it back to what is saved is not a change.
        model.provider = .fish
        model.language = "fr"
        model.setVoice(ProviderVoice(id: "c1", name: "Clémence"), for: "A")
        model.update { $0.speed = 1.0 }
        XCTAssertFalse(model.hasChanges)

        model.update { $0.roles["narrator"]?.style = "posée" }
        model.discardChanges()
        XCTAssertEqual(model.draft?.roles["narrator"]?.style, "calme")
    }

    func testVoiceListAndQuery() throws {
        let list = try decode(ProviderVoiceList.self, """
        {"voices": [{"id": "c1", "name": "Clémence", "languages": ["fr"], "gender": "female", "official": true,
                     "sample_url": "/samples/c1.mp3"},
                    {"id": 77, "name": "", "languages": null}],
         "note": "Pick a French voice."}
        """)
        XCTAssertEqual(list.voices.map(\.id), ["c1", "77"])
        XCTAssertEqual(list.voices[1].name, "77", "a voice without a name shows its id")
        XCTAssertFalse(list.voices[1].official)
        XCTAssertEqual(list.note, "Pick a French voice.")
        XCTAssertEqual(LinksAPI.query(["provider": "fish", "q": "voix & accent", "language": "fr"]),
                       "?language=fr&provider=fish&q=voix%20%26%20accent")
        XCTAssertEqual(LinksAPI.query([:]), "")
    }
}
