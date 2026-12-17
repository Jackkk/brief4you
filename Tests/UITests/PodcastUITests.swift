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
}
