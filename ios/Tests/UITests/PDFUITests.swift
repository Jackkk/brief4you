import XCTest

/// PDF import, summaries, project membership and mixed podcasts against the local mock
/// (Tests/mock/mock_documents.py). The system file picker is replaced by UITEST_PICKED_PDF (debug builds only).
final class PDFUITests: MockUITestCase {
    static let introVideo = "https://www.youtube.com/watch?v=zjkBMFhNj_g"

    /// A small PDF on this Mac that the app "picks" instead of showing the system picker.
    private func fixture(_ name: String) throws -> String {
        let folder = URL(filePath: "/tmp/brief4you-fixtures", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        // Distinct bytes per file: the server de-duplicates identical PDFs.
        try Data("%PDF-1.4\n% \(name) \(UUID().uuidString)\n%%EOF\n".utf8).write(to: file)
        return file.path
    }

    private func launch(picking name: String? = nil) throws -> XCUIApplication {
        let app = XCUIApplication()
        if let name {
            app.launchEnvironment["UITEST_PICKED_PDF"] = try fixture(name)
        }
        app.launchArguments += ["-apiBaseURL", Self.mockBase]
        app.launch()
        if app.buttons["signInButton"].waitForExistence(timeout: 5), !app.buttons["tab-links"].exists {
            app.terminate()
            return launchSignedIn(environment: app.launchEnvironment)
        }
        XCTAssertTrue(app.buttons["tab-links"].waitForExistence(timeout: 30))
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func text(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }

    // MARK: - Flows

    func test1_UploadFromDeviceShowsSummaryAndCoverage() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let app = try launch(picking: "mixed-long-field-notes.pdf")

        app.buttons["tab-links"].tap()
        let addPDF = app.buttons["addPDFButton"]
        XCTAssertTrue(addPDF.waitForExistence(timeout: 10))
        addPDF.tap()
        XCTAssertTrue(app.buttons["choosePDFButton"].waitForExistence(timeout: 5))
        screenshot(app, "pdf-01-import-sheet-en")
        app.buttons["choosePDFButton"].tap()

        // The sheet closes, the summary starts on its own, then the coverage warning appears.
        XCTAssertTrue(element(app, "analyzingProgress").waitForExistence(timeout: 15))
        screenshot(app, "pdf-02-summarising-en")
        XCTAssertTrue(element(app, "pagesNotCoveredWarning").waitForExistence(timeout: 30))
        XCTAssertTrue(text(app, containing: "leaves out 80 scanned pages").exists)
        XCTAssertTrue(text(app, containing: "80 pages are scanned images").exists)
        XCTAssertTrue(app.buttons["Mixed long field notes"].exists, "the title opens the PDF")
        screenshot(app, "pdf-03-coverage-warning-en")

        let stored = try XCTUnwrap((try api("GET", "/api/links") as? [[String: Any]])?.first)
        XCTAssertEqual(stored["source_type"] as? String, "pdf")
        XCTAssertEqual(stored["analysis_status"] as? String, "done")
    }

    func test2_ImportFromAddressErrorsAndScannedPDF() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let app = try launch()
        app.buttons["addPDFButton"].tap()
        let field = app.textFields["pdfURLField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://example.org/page.html")
        app.buttons["importPDFURLButton"].tap()
        XCTAssertTrue(text(app, containing: "doesn't point to a PDF").waitForExistence(timeout: 15))
        screenshot(app, "pdf-04-url-error-en")

        // Encrypted: refused, nothing saved.
        app.buttons["Cancel"].tap()
        app.buttons["addPDFButton"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://example.org/encrypted-plan.pdf")
        app.buttons["importPDFURLButton"].tap()
        XCTAssertTrue(text(app, containing: "password").waitForExistence(timeout: 15))

        app.buttons["Cancel"].tap()
        app.buttons["addPDFButton"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://example.org/scanned-board-minutes.pdf")
        app.buttons["importPDFURLButton"].tap()
        XCTAssertTrue(app.buttons["Scanned board minutes"].waitForExistence(timeout: 20))
        XCTAssertTrue(text(app, containing: "Scanned PDF (page images, no text layer).").exists)
        // The new PDF's summary (other rows have their own analysisToggle).
        let toggle = app.buttons.matching(NSPredicate(format: "identifier == 'analysisToggle' AND label CONTAINS 'page images read'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        screenshot(app, "pdf-05-scanned-summary-en")
        // Read page by page, so nothing is left out (the library may also hold test 1's partially covered PDF).
        let scanned = try XCTUnwrap((try api("GET", "/api/links") as? [[String: Any]])?.first { $0["title"] as? String == "Scanned board minutes" })
        let document = try XCTUnwrap(scanned["document"] as? [String: Any])
        XCTAssertEqual(document["analysis_mode"] as? String, "pages")
        XCTAssertEqual((document["analysis_pages_not_covered"] as? Int) ?? 0, 0)
    }

    func test3_ProjectWithVideoAndPDFFeedsPodcast() throws {
        try api("PATCH", "/api/me", ["language": "en"])
        let projectID = try ensureProject("Mixed sources")
        let links = try api("GET", "/api/links") as? [[String: Any]] ?? []
        let intro = try XCTUnwrap(links.first { $0["url"] as? String == Self.introVideo }?["id"] as? Int)
        try api("POST", "/api/projects/\(projectID)/links", ["link_ids": [intro]])

        let app = try launch(picking: "report-2025.pdf")
        app.buttons["tab-projects"].tap()
        let row = app.buttons["projectRow-Mixed sources"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let addPDF = app.buttons["addPDFButton"]
        XCTAssertTrue(addPDF.waitForExistence(timeout: 10))
        addPDF.tap()
        XCTAssertTrue(app.staticTexts["It will be added to the project “Mixed sources”."].waitForExistence(timeout: 5))
        app.buttons["choosePDFButton"].tap()
        XCTAssertTrue(app.buttons["Report 2025"].waitForExistence(timeout: 20))
        screenshot(app, "pdf-06-project-mixed-en")
        let members = try api("GET", "/api/projects/\(projectID)/links") as? [[String: Any]] ?? []
        XCTAssertEqual(members.count, 2)

        // Podcast: the video and the PDF can be ticked together.
        app.buttons["tab-podcast"].tap()
        let podcastRow = app.buttons["podcastProject-Mixed sources"]
        XCTAssertTrue(podcastRow.waitForExistence(timeout: 15))
        podcastRow.tap()
        let video = app.buttons["podcastVideo-Intro to Large Language Models"]
        let pdf = app.buttons["podcastVideo-Report 2025"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 10))
        XCTAssertTrue(pdf.isEnabled, "a PDF with text can be used before its summary is ready")
        video.tap()
        pdf.tap()
        XCTAssertTrue(text(app, containing: "1 video and 1 document ticked.").waitForExistence(timeout: 5))
        screenshot(app, "pdf-07-podcast-mixed-en")
        let create = app.buttons["createPodcast-google"]
        for _ in 0..<6 where !create.isHittable { app.swipeUp() }
        create.tap()
        XCTAssertTrue(app.staticTexts["podcastEstimate"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["confirmPodcast"].exists, "no missing source: the mixed podcast can be made")
        app.buttons["cancelPodcast"].tap()
    }

    func test4_FrenchLibrary() throws {
        try api("PATCH", "/api/me", ["language": "fr"])
        let app = try launch()
        XCTAssertTrue(app.buttons["Ajouter un PDF"].waitForExistence(timeout: 10))
        app.segmentedControls["layoutPicker"].buttons["Liste"].tap() // the view chosen by an earlier test is kept
        let warning = element(app, "pagesNotCoveredWarning")
        for _ in 0..<10 where !warning.waitForExistence(timeout: 2) || !warning.isHittable { app.swipeUp() }
        XCTAssertTrue(warning.exists)
        XCTAssertTrue(text(app, containing: "Ce résumé laisse de côté 80 pages scannées").exists)
        screenshot(app, "pdf-08-library-fr")
        for _ in 0..<6 { app.swipeDown() }
        app.buttons["addPDFButton"].tap()
        XCTAssertTrue(app.buttons["choosePDFButton"].waitForExistence(timeout: 5))
        screenshot(app, "pdf-09-import-sheet-fr")
    }
}
