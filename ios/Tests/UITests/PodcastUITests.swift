import XCTest

/// End-to-end Podcast tab flows against the local mock server (Tests/mock/mock_podcasts.py).
/// The mock never calls a real voice service; its audio is a short MP3 made on this Mac.
final class PodcastUITests: MockUITestCase {
    static let introVideo = "https://www.youtube.com/watch?v=zjkBMFhNj_g"
    static let batteryVideo = "https://www.youtube.com/watch?v=podcastBattery1"
    static let notAnalysedVideo = "https://www.youtube.com/watch?v=wjZofJX0v4M"

    /// A project holding the given saved videos (the battery video is saved first if needed).
    private func project(_ name: String, videos: [String]) throws -> Int {
        if videos.contains(Self.batteryVideo), try !links().contains(where: { $0["url"] as? String == Self.batteryVideo }) {
            try api("POST", "/api/links", ["url": Self.batteryVideo, "title": "How solid-state batteries work"])
        }
        let id = try ensureProject(name)
        let all = try links()
        let ids = videos.compactMap { url in all.first { $0["url"] as? String == url }?["id"] as? Int }
        XCTAssertEqual(ids.count, videos.count)
        try api("POST", "/api/projects/\(id)/links", ["link_ids": ids])
        return id
    }

    private func links() throws -> [[String: Any]] {
        try api("GET", "/api/links") as? [[String: Any]] ?? []
    }

    private func openProject(_ app: XCUIApplication, _ name: String) {
        app.buttons["tab-podcast"].tap()
        let row = app.buttons["podcastProject-\(name)"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(app.staticTexts["podcastProjectTitle"].waitForExistence(timeout: 10))
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Scrolls down until the element is on screen.
    private func reveal(_ app: XCUIApplication, _ element: XCUIElement, timeout: TimeInterval = 10) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout))
        for _ in 0..<6 where !element.isHittable {
            app.swipeUp()
        }
    }

    // MARK: - Flows

    func test1_CreateDownloadAndPlay() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        _ = try project("EV research", videos: [Self.introVideo, Self.batteryVideo, Self.notAnalysedVideo])
        let app = launchSignedIn()
        openProject(app, "EV research")

        // Videos without an analysis can't be ticked.
        XCTAssertFalse(app.buttons["podcastVideo-Transformers, explained visually"].isEnabled)
        let create = app.buttons["createPodcast-google"]
        XCTAssertFalse(create.isEnabled, "nothing ticked yet")
        app.buttons["podcastVideo-Intro to Large Language Models"].tap()
        app.buttons["podcastVideo-How solid-state batteries work"].tap()
        XCTAssertTrue(app.buttons["podcastVideo-Intro to Large Language Models"].isSelected)
        app.buttons["Two hosts"].tap()
        app.buttons["5 min"].tap()
        screenshot(app, "podcast-01-choose-en")

        reveal(app, create)
        create.tap()
        let estimate = app.staticTexts["podcastEstimate"]
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        XCTAssertTrue(estimate.label.hasPrefix("Estimated cost: at most"), estimate.label)
        reveal(app, app.buttons["confirmPodcast"])
        screenshot(app, "podcast-02-estimate-en")

        // Changing a choice drops the estimate: the user confirms what they see.
        app.buttons["10 min"].tap()
        XCTAssertTrue(estimate.waitForNonExistence(timeout: 5))
        app.buttons["5 min"].tap()
        create.tap()
        XCTAssertTrue(app.buttons["confirmPodcast"].waitForExistence(timeout: 10))
        app.buttons["confirmPodcast"].tap()

        let working = element(app, "podcastWorking")
        XCTAssertTrue(working.waitForExistence(timeout: 10))
        reveal(app, working)
        XCTAssertFalse(create.isEnabled, "one podcast at a time")
        screenshot(app, "podcast-03-progress-en")

        let saved = element(app, "podcastSaved")
        XCTAssertTrue(saved.waitForExistence(timeout: 45), "the finished podcast is downloaded automatically")
        reveal(app, saved)
        let cost = app.staticTexts["podcastCost"].firstMatch
        XCTAssertTrue(cost.label.hasPrefix("Estimated cost from usage"), cost.label)
        let length = element(app, "podcastLength")
        XCTAssertTrue(length.label.contains("of the 5 min asked"), length.label)
        XCTAssertFalse(element(app, "podcastLengthReason").exists, "no explanation when the length is right")
        screenshot(app, "podcast-04-ready-en")

        app.buttons["playPodcast"].firstMatch.tap()
        XCTAssertTrue(element(app, "playerBar").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["playerPlayPause"].waitForExistence(timeout: 5))
        screenshot(app, "podcast-05-playing-en")

        // The tab's own list shows every podcast, with its project; the player stays at the bottom.
        app.buttons["backToPodcasts"].tap()
        reveal(app, app.buttons["playPodcast"].firstMatch)
        XCTAssertTrue(element(app, "playerBar").exists)
        screenshot(app, "podcast-06-list-en")
    }

    func test2_FailedPodcastAsksBeforeRetrying() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        _ = try project("Retry fail test", videos: [Self.introVideo])
        let app = launchSignedIn()
        openProject(app, "Retry fail test")
        app.buttons["tickAllVideos"].tap()
        let create = app.buttons["createPodcast-fish"]
        reveal(app, create)
        create.tap()
        XCTAssertTrue(app.buttons["confirmPodcast"].waitForExistence(timeout: 10))
        app.buttons["confirmPodcast"].tap()

        let failed = element(app, "podcastFailed")
        XCTAssertTrue(failed.waitForExistence(timeout: 45))
        reveal(app, app.buttons["retryPodcast"])
        app.swipeUp()
        XCTAssertTrue(failed.label.contains("didn't answer in time"), failed.label)
        screenshot(app, "podcast-07-failed-en")

        app.buttons["retryPodcast"].tap()
        let retryAnyway = app.alerts.buttons["Retry anyway"]
        XCTAssertTrue(retryAnyway.waitForExistence(timeout: 10), "a retry that may be billed twice needs a yes")
        screenshot(app, "podcast-08-retry-confirm-en")
        retryAnyway.tap()
        XCTAssertTrue(element(app, "podcastSaved").waitForExistence(timeout: 45))
    }

    func test3_BudgetUsedUpIsExplained() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        _ = try project("Budget test", videos: [Self.introVideo])
        let app = launchSignedIn()
        openProject(app, "Budget test")
        app.buttons["tickAllVideos"].tap()
        let create = app.buttons["createPodcast-google"]
        reveal(app, create)
        create.tap()
        let error = app.staticTexts["createPodcastError"]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.label.contains("budget is used up"), error.label)
        XCTAssertFalse(app.buttons["confirmPodcast"].exists, "nothing to confirm when the server refuses")
    }

    func test4_FrenchProfile() throws {
        try api("PATCH", "/api/me", ["language": "fr"])
        _ = try project("Veille batteries", videos: [Self.introVideo, Self.batteryVideo])
        let app = launchSignedIn()
        openProject(app, "Veille batteries")
        XCTAssertEqual(app.buttons["createPodcast-google"].label, "Créer le podcast avec Google")
        XCTAssertTrue(app.buttons["Deux animateurs"].exists)
        app.buttons["tickAllVideos"].tap()
        XCTAssertTrue(app.buttons["Tout décocher"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 vidéos cochées."].exists)
        sleep(1)
        screenshot(app, "podcast-09-choose-fr")
        app.buttons["backToPodcasts"].tap()
        reveal(app, app.buttons["playPodcast"].firstMatch)
        screenshot(app, "podcast-10-list-fr")
    }

    func test5_AdminEditsTheScriptPrompt() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let app = launchSignedIn()
        app.buttons["tab-prompts"].tap()
        let field = element(app, "podcastPromptField")
        reveal(app, field, timeout: 15)
        screenshot(app, "podcast-11-admin-prompt-en")
    }

    func test6_ThinSourcesAreWarnedAndTheShortResultExplained() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        _ = try project("Thin sources test", videos: [Self.introVideo])
        let app = launchSignedIn()
        openProject(app, "Thin sources test")
        app.buttons["tickAllVideos"].tap()
        app.buttons["Two hosts"].tap()
        app.buttons["10 min"].tap()
        let create = app.buttons["createPodcast-fish"]
        reveal(app, create)
        create.tap()

        let warning = element(app, "podcastLengthWarning")
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        XCTAssertTrue(warning.label.contains("probably be shorter"), warning.label)
        XCTAssertTrue(element(app, "podcastPlannedLength").label.contains("1,750 words"))
        let confirm = app.buttons["confirmPodcast"]
        reveal(app, confirm)
        XCTAssertTrue(confirm.isEnabled, "a warning never blocks creating")
        screenshot(app, "podcast-12-length-warning-en")
        confirm.tap()

        let saved = element(app, "podcastSaved")
        XCTAssertTrue(saved.waitForExistence(timeout: 45))
        let length = element(app, "podcastLength")
        reveal(app, length)
        XCTAssertTrue(length.label.hasPrefix("Shorter than asked: 5:48 of 10 min"), length.label)
        XCTAssertTrue(element(app, "podcastLengthReason").label.contains("too thin for 10 minutes"))
        XCTAssertTrue(element(app, "podcastVoices").label.hasPrefix("Voices: Emma (Fish Official) (“cheerful”)"))
        screenshot(app, "podcast-13-length-short-en")
    }

    func test7_AdminChoosesTheVoicesSentToTheService() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        try api("DELETE", "/api/podcast-tts-settings")
        defer { _ = try? api("DELETE", "/api/podcast-tts-settings") }
        let app = launchSignedIn()
        app.buttons["tab-prompts"].tap()
        let card = element(app, "podcastVoicesCard")
        reveal(app, element(app, "ttsProvider"), timeout: 15)
        XCTAssertTrue(card.exists)
        app.buttons["Fish Audio"].tap()
        app.buttons["Français"].tap()
        let voiceA = element(app, "voiceName-A")
        reveal(app, voiceA)
        XCTAssertEqual(voiceA.label, "Clémence (Fish Official)")
        XCTAssertTrue(element(app, "voicesState").label.contains("Default voices"))
        screenshot(app, "podcast-14-admin-voices-en")

        app.buttons["changeVoice-A"].tap()
        let thomas = app.buttons["voice-a9b8c7d6e5f44a3b2c1d0e9f8a7b6c5d"]
        XCTAssertTrue(thomas.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["voice-e58b0d7efca34eb38d5c4985e378abcb"].exists, "only voices for French")
        screenshot(app, "podcast-15-voice-picker-en")
        thomas.tap()
        XCTAssertTrue(voiceA.waitForExistence(timeout: 5))
        XCTAssertEqual(voiceA.label, "Thomas (Fish Official)")

        let direction = element(app, "voiceDirection-A")
        reveal(app, direction)
        // Tap at the end of the text so typing adds to it.
        direction.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        direction.typeText(", accent parisien")
        XCTAssertTrue(element(app, "voicesUnsaved").exists)
        let save = app.buttons["saveVoices"]
        reveal(app, save)
        save.tap()
        XCTAssertTrue(app.buttons["resetVoices"].waitForExistence(timeout: 10), "saved and now customised")

        let settings = try api("GET", "/api/podcast-tts-settings") as? [String: Any]
        let fishFR = ((settings?["settings"] as? [String: Any])?["fish"] as? [String: Any])?["fr"] as? [String: Any]
        let roleA = (fishFR?["roles"] as? [String: Any])?["A"] as? [String: Any]
        XCTAssertEqual(roleA?["voice_id"] as? String, "a9b8c7d6e5f44a3b2c1d0e9f8a7b6c5d")
        XCTAssertEqual(roleA?["label"] as? String, "Thomas (Fish Official)")
        XCTAssertEqual(roleA?["style"] as? String, "enjouée, accent parisien")

        let preview = element(app, "voicesPreview")
        reveal(app, preview)
        app.buttons["What is sent to Fish Audio"].tap()
        let sent = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "[enjouée, accent parisien]")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "the preview shows the saved direction")
        app.swipeUp()
        screenshot(app, "podcast-16-voices-preview-en")
    }
}
