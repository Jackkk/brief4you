import XCTest

/// End-to-end Projects flows against the local mock server (Tests/mock/mock_server.py).
/// Tests run in name order and share the mock's state.
final class ProjectsUITests: XCTestCase {
    static let mockBase = ProcessInfo.processInfo.environment["MOCK_BASE_URL"] ?? "http://127.0.0.1:8766"
    static let introVideo = "https://www.youtube.com/watch?v=zjkBMFhNj_g"
    static let neuralVideo = "https://www.youtube.com/watch?v=aircAruvnKk"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        _ = try? api("PATCH", "/api/me", ["language": "en"])
    }

    // MARK: - Flows

    func test1_ProjectLifecycle() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let app = launchSignedIn()

        app.buttons["tab-projects"].tap()
        let nameField = app.textFields["newProjectField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        nameField.tap()
        nameField.typeText("AI basics")
        app.buttons["createProjectButton"].tap()
        let row = app.buttons["projectRow-AI basics"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.staticTexts["projectTitle"].waitForExistence(timeout: 10))

        // Nothing analysed yet: no button, just a hint.
        let generate = app.buttons["generateSummaryButton"]
        XCTAssertTrue(app.staticTexts["Add analysed videos to this project to generate a summary."].exists)
        XCTAssertFalse(generate.exists)

        addVideos(app, ["Intro to Large Language Models", "SwiftUI documentation"])
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        waitUntil(generate, enabled: true)
        generate.tap()
        XCTAssertTrue(app.staticTexts["summaryLastRefreshed"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Up to date"].exists)
        screenshot(app, "01-project-summary-en")

        // A new video makes the summary outdated until it's updated.
        addVideos(app, ["Transformers, explained visually"])
        XCTAssertTrue(app.staticTexts["Needs update"].waitForExistence(timeout: 10))
        XCTAssertEqual(generate.label, "Update summary")
        screenshot(app, "02-project-needs-update-en")
        generate.tap()
        XCTAssertTrue(app.staticTexts["Up to date"].waitForExistence(timeout: 20))

        app.buttons["backToProjects"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        screenshot(app, "03-projects-list-en")

        // Library: project tags, and the per-video project picker (create + tick a new project).
        app.buttons["tab-links"].tap()
        let edit = app.buttons.matching(identifier: "editProjects").firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        screenshot(app, "04-library-project-tags-en")
        edit.tap()
        let sheetField = app.textFields["newProjectField"]
        XCTAssertTrue(sheetField.waitForExistence(timeout: 5))
        sheetField.tap()
        sheetField.typeText("Climate talks")
        app.buttons["createProjectButton"].tap()
        let newChoice = app.buttons["project-Climate talks"]
        XCTAssertTrue(newChoice.waitForExistence(timeout: 10))
        XCTAssertTrue(newChoice.isSelected)
        screenshot(app, "05-video-projects-sheet-en")
        app.buttons["saveProjects"].tap()
        XCTAssertTrue(app.buttons["Climate talks"].waitForExistence(timeout: 10) ||
                      app.staticTexts["Climate talks"].waitForExistence(timeout: 1))

        // Deleting a project keeps its videos.
        let before = try links().count
        app.buttons["tab-projects"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["deleteProjectButton"].tap()
        let confirm = app.sheets.buttons["Delete project"].exists
            ? app.sheets.buttons["Delete project"]
            : app.buttons.matching(NSPredicate(format: "label == 'Delete project' AND identifier != 'deleteProjectButton'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["projectRow-Climate talks"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["projectRow-AI basics"].exists)
        XCTAssertEqual(try links().count, before)
    }

    func test2_ShareAddsProjectsWithoutRemovingOthers() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let research = try ensureProject("Research")
        let later = try ensureProject("Watch later")
        let intro = try XCTUnwrap(links().first { $0["url"] as? String == Self.introVideo })
        let introID = try XCTUnwrap(intro["id"] as? Int)
        try api("POST", "/api/projects/\(research)/links", ["link_ids": [introID]])
        launchSignedIn().terminate()

        // The video is already saved and already in "Research".
        let share = launchShare(Self.introVideo)
        let locked = share.buttons["project-Research"]
        XCTAssertTrue(locked.waitForExistence(timeout: 30))
        XCTAssertFalse(locked.isEnabled)
        XCTAssertTrue(locked.isSelected)
        share.buttons["project-Watch later"].tap()
        let add = share.buttons["addToProjectsButton"]
        waitUntil(add, enabled: true)
        screenshot(share, "06-share-pick-projects-en")
        add.tap()
        let done = share.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added to Watch later'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        screenshot(share, "07-share-added-en")

        let projectIDs = try XCTUnwrap(link(introID)["project_ids"] as? [Int])
        XCTAssertTrue(projectIDs.contains(research), "existing project must be kept")
        XCTAssertTrue(projectIDs.contains(later))
    }

    func test2b_ShareAddToSeveralProjectsIsAllOrNothing() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let podcasts = try ensureProject("Podcasts")
        let temp = try ensureProject("Temporary")
        let neural = try XCTUnwrap(links().first { $0["url"] as? String == Self.neuralVideo })
        let neuralID = try XCTUnwrap(neural["id"] as? Int)
        let before = try XCTUnwrap(link(neuralID)["project_ids"] as? [Int])
        let analysisBefore = try link(neuralID)["analysis_error"] as? String

        let share = launchShare(Self.neuralVideo)
        let tempRow = share.buttons["project-Temporary"]
        XCTAssertTrue(tempRow.waitForExistence(timeout: 30))
        share.buttons["project-Podcasts"].tap()
        tempRow.tap()
        let add = share.buttons["addToProjectsButton"]
        waitUntil(add, enabled: true)
        XCTAssertEqual(add.label, "Add to 2 projects")

        // "Temporary" is deleted (e.g. on the website) before the user taps Add: nothing at all is added.
        try api("DELETE", "/api/projects/\(temp)")
        add.tap()
        let error = share.staticTexts["projectsErrorText"]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.label.hasPrefix("A project was deleted meanwhile"))
        XCTAssertEqual(try link(neuralID)["project_ids"] as? [Int], before, "a failed add must not write anything")
        XCTAssertFalse(share.buttons["project-Temporary"].waitForExistence(timeout: 2), "the deleted project leaves the list")
        XCTAssertTrue(share.buttons["project-Podcasts"].isSelected, "the remaining choice is kept")

        add.tap()
        XCTAssertTrue(share.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added to Podcasts'")).firstMatch
            .waitForExistence(timeout: 10))
        let after = try XCTUnwrap(link(neuralID)["project_ids"] as? [Int])
        XCTAssertEqual(Set(after), Set(before).union([podcasts]))
        XCTAssertEqual(try link(neuralID)["analysis_error"] as? String, analysisBefore, "adding to projects never re-analyses")
    }

    func test3_FrenchSummaryAndShare() throws {
        try api("PATCH", "/api/me", ["language": "fr"])
        let project = try ensureProject("Veille IA")
        let ids = try links().compactMap { $0["id"] as? Int }
        try api("POST", "/api/projects/\(project)/links", ["link_ids": ids])

        let app = launchSignedIn()
        app.buttons["tab-projects"].tap()
        let row = app.buttons["projectRow-Veille IA"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let generate = app.buttons["generateSummaryButton"]
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        XCTAssertEqual(generate.label, "Générer la synthèse")
        generate.tap()
        XCTAssertTrue(app.staticTexts["summaryLastRefreshed"].waitForExistence(timeout: 20))
        screenshot(app, "08-project-summary-fr")
        app.terminate()

        let share = launchShare(Self.introVideo)
        let locked = share.buttons["project-Veille IA"]
        XCTAssertTrue(locked.waitForExistence(timeout: 30))
        XCTAssertFalse(locked.isEnabled)
        screenshot(share, "09-share-projects-fr")
    }

    // MARK: - App helpers

    private func launchSignedIn() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-apiBaseURL", Self.mockBase]
        app.launch()
        let signIn = app.buttons["signInButton"]
        let tabs = app.buttons["tab-links"]
        if signIn.waitForExistence(timeout: 5), !tabs.exists {
            signIn.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let continueButton = springboard.buttons["Continue"]
            if continueButton.waitForExistence(timeout: 10) { continueButton.tap() }
        }
        XCTAssertTrue(tabs.waitForExistence(timeout: 30))
        return app
    }

    private func launchShare(_ url: String) -> XCUIApplication {
        let share = XCUIApplication(bundleIdentifier: "com.example999.MyTestApp.ShareHost")
        share.launchArguments += ["-apiBaseURL", Self.mockBase, "-shareURL", url]
        share.launch()
        return share
    }

    private func addVideos(_ app: XCUIApplication, _ titles: [String]) {
        app.buttons["addVideosButton"].tap()
        for title in titles {
            let choice = app.buttons["video-\(title)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
        }
        app.buttons["confirmAddVideos"].tap()
        XCTAssertTrue(app.buttons["video-\(titles[0])"].waitForNonExistence(timeout: 10))
    }

    private func waitUntil(_ element: XCUIElement, enabled: Bool, timeout: TimeInterval = 15) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == %@", NSNumber(value: enabled)), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed)
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Mock server helpers (the mock treats X-API-Key as the admin user)

    @discardableResult
    private func api(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> Any? {
        var request = URLRequest(url: URL(string: Self.mockBase + path)!)
        request.httpMethod = method
        request.setValue("mock", forHTTPHeaderField: "X-API-Key")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        var result: Result<(Data, Int), Error> = .failure(URLError(.timedOut))
        let done = expectation(description: "\(method) \(path)")
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure(error)
            } else {
                result = .success((data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
            }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 30)
        let (data, status) = try result.get()
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse, userInfo: ["status": status]) }
        return data.isEmpty ? nil : try JSONSerialization.jsonObject(with: data)
    }

    private func links() throws -> [[String: Any]] {
        try api("GET", "/api/links") as? [[String: Any]] ?? []
    }

    private func link(_ id: Int) throws -> [String: Any] {
        try api("GET", "/api/links/\(id)") as? [String: Any] ?? [:]
    }

    /// The id of the project with this name, created if needed.
    private func ensureProject(_ name: String) throws -> Int {
        let projects = try api("GET", "/api/projects") as? [[String: Any]] ?? []
        if let id = projects.first(where: { $0["name"] as? String == name })?["id"] as? Int {
            return id
        }
        let created = try api("POST", "/api/projects", ["name": name]) as? [String: Any]
        return try XCTUnwrap(created?["id"] as? Int)
    }
}
