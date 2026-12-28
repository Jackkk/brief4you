import XCTest

/// Video player with chapters, PDF viewer, thumbnails and library views, admin display settings,
/// against the local mock (Tests/mock/mock_media.py). The YouTube player is a local stand-in
/// (UITEST_FAKE_YOUTUBE), so nothing is loaded from YouTube except the public thumbnails.
final class MediaUITests: MockUITestCase {
    static let introVideo = "https://www.youtube.com/watch?v=zjkBMFhNj_g"

    private func launch(_ language: String = "en") throws -> XCUIApplication {
        try api("PATCH", "/api/me", ["language": language])
        return launchSignedIn(environment: ["UITEST_FAKE_YOUTUBE": "1"])
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func text(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }

    private func play(_ app: XCUIApplication, _ label: String) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), label)
        if !button.isHittable { app.swipeUp() }
        button.tap()
    }

    private func chooseLayout(_ app: XCUIApplication, _ name: String) {
        let picker = app.segmentedControls["layoutPicker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.buttons[name].tap()
    }

    private func wait(_ element: XCUIElement, _ format: String, _ value: String, timeout: TimeInterval = 10) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, value), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed, "\(format) \(value)")
    }

    /// A swipe on the pictures scrolls the library (the picture buttons must not swallow the drag).
    private func assertScrolls(_ app: XCUIApplication) {
        let first = app.buttons["playButton"].firstMatch
        let before = first.frame.minY
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(!first.exists || first.frame.minY < before - 100, "the library didn't scroll")
        app.swipeDown(); app.swipeDown(); app.swipeDown()
    }

    private func close(_ app: XCUIApplication, _ id: String) {
        app.buttons[id].tap()
        XCTAssertTrue(app.buttons[id].waitForNonExistence(timeout: 5))
    }

    // MARK: - Flows

    func test1_ThumbnailsAndCreatorChapters() throws {
        try api("DELETE", "/api/display-settings")
        let app = try launch()
        chooseLayout(app, "Thumbnails")
        XCTAssertTrue(app.buttons["Play the video: Intro to Large Language Models"].waitForExistence(timeout: 15))
        sleep(2) // Thumbnails from i.ytimg.com
        screenshot(app, "media-01-thumbnails-en")
        assertScrolls(app)

        play(app, "Play the video: Intro to Large Language Models")
        let source = element(app, "chapterSource")
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        XCTAssertEqual(source.label, "From the creator")
        XCTAssertTrue(element(app, "youtubePlayer").exists)
        let chapter = app.buttons["chapter-304"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 5))
        XCTAssertTrue(chapter.label.contains("LLM training"))
        chapter.tap()
        wait(chapter, "value == %@", "Playing")
        screenshot(app, "media-02-player-creator-chapters-en")
        close(app, "closePlayer")
    }

    func test2_AIChaptersMadeOnFirstView() throws {
        let app = try launch()
        chooseLayout(app, "Thumbnails")
        play(app, "Play the video: But what is a neural network?")
        XCTAssertTrue(element(app, "chaptersLoading").waitForExistence(timeout: 10))
        screenshot(app, "media-03-chapters-preparing-en")
        let source = element(app, "chapterSource")
        XCTAssertTrue(source.waitForExistence(timeout: 20))
        XCTAssertEqual(source.label, "AI chapters")
        XCTAssertTrue(text(app, containing: "Made by AI from the transcript").exists)
        XCTAssertTrue(app.buttons["chapter-402"].exists)
        screenshot(app, "media-04-player-ai-chapters-en")
        close(app, "closePlayer")
    }

    func test3_NotEmbeddableAndChapterErrorRetry() throws {
        let app = try launch()
        chooseLayout(app, "Thumbnails")
        play(app, "Play the video: Transformers, explained visually")
        XCTAssertTrue(text(app, containing: "doesn't allow it to be played in other apps").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "youtubePlayer").exists, "no player when the owner forbids embedding")
        XCTAssertTrue(app.buttons["openInYouTube"].exists)
        let error = element(app, "chaptersError")
        XCTAssertTrue(error.waitForExistence(timeout: 20))
        XCTAssertTrue(error.label.contains("temporarily unavailable"))
        screenshot(app, "media-05-not-embeddable-chapter-error-en")
        app.buttons["retryChapters"].tap()
        XCTAssertTrue(element(app, "chapterSource").waitForExistence(timeout: 20))
        close(app, "closePlayer")
    }

    func test4_PlayerErrorAndNoChapters() throws {
        try api("POST", "/api/links", ["url": "https://www.youtube.com/watch?v=noembednoch", "title": "Private concert"])
        let app = try launch()
        chooseLayout(app, "List")
        play(app, "Play the video: Private concert")
        XCTAssertTrue(text(app, containing: "doesn't allow it to be played in other apps. Open it in YouTube").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "chaptersNote").waitForExistence(timeout: 20))
        screenshot(app, "media-06-player-error-no-chapters-en")
        close(app, "closePlayer")
    }

    func test5_PDFViewerAndGallery() throws {
        try api("POST", "/api/documents/from-url", ["url": "https://example.org/files/annual-report.pdf"])
        let app = try launch()
        chooseLayout(app, "Gallery")
        XCTAssertTrue(element(app, "gallery").waitForExistence(timeout: 10))
        sleep(2)
        screenshot(app, "media-07-gallery-en")
        assertScrolls(app)

        play(app, "Read the PDF: Annual report")
        // The mock's PDF has one page, so there is no "Page X of Y" badge.
        XCTAssertTrue(element(app, "pdfView").waitForExistence(timeout: 15))
        XCTAssertFalse(element(app, "pdfPageIndicator").exists)
        XCTAssertTrue(app.buttons["sharePDF"].exists)
        screenshot(app, "media-08-pdf-viewer-en")
        close(app, "closePDF")

        chooseLayout(app, "List")
        XCTAssertTrue(app.buttons["Play the video: Intro to Large Language Models"].waitForExistence(timeout: 5))
        screenshot(app, "media-09-list-en")
    }

    func test6_AdminDisplaySettingsAndChapterPrompt() throws {
        try api("DELETE", "/api/display-settings")
        try api("DELETE", "/api/chapter-prompt")
        let app = try launch()
        app.buttons["tab-prompts"].tap()
        let card = element(app, "displaySettingsState")
        for _ in 0..<12 where !card.isHittable { app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "chapterPromptField").exists)
        let picker = app.segmentedControls["defaultLayoutPicker"]
        picker.buttons["Gallery"].tap()
        app.buttons["saveDisplaySettings"].tap()
        wait(card, "label == %@", "Customised settings.")
        screenshot(app, "media-10-admin-display-en")
        let saved = try XCTUnwrap(try api("GET", "/api/display-settings") as? [String: Any])
        XCTAssertEqual(saved["default_library_view"] as? String, "gallery")
        try api("DELETE", "/api/display-settings")
    }

    func test7_FrenchGalleryAndPlayer() throws {
        let app = try launch("fr")
        chooseLayout(app, "Galerie")
        XCTAssertTrue(app.buttons["Lire la vidéo : Intro to Large Language Models"].waitForExistence(timeout: 15))
        sleep(2)
        screenshot(app, "media-11-gallery-fr")
        play(app, "Lire la vidéo : Intro to Large Language Models")
        let source = element(app, "chapterSource")
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        XCTAssertEqual(source.label, "Du créateur")
        XCTAssertTrue(text(app, containing: "Chapitres").exists)
        screenshot(app, "media-12-player-fr")
        close(app, "closePlayer")
    }

    func test8_ShareSheetSuggestsTheApp() throws {
        _ = try launch()
        let share = XCUIApplication(bundleIdentifier: "com.example999.MyTestApp.ShareHost")
        share.launchArguments += ["-apiBaseURL", Self.mockBase, "-shareURL", Self.introVideo]
        share.launch()
        let hint = share.descendants(matching: .any)["openAppHint"].firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 30))
        screenshot(share, "media-13-share-hint-en")
    }
}
