import XCTest

/// Shared helpers for the UI tests that run against the local mock server (Tests/mock).
class MockUITestCase: XCTestCase {
    static let mockBase = ProcessInfo.processInfo.environment["MOCK_BASE_URL"] ?? "http://127.0.0.1:8766"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        _ = try? api("PATCH", "/api/me", ["language": "en"])
    }

    func launchSignedIn(environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment.merge(environment) { $1 }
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


    func waitUntil(_ element: XCUIElement, enabled: Bool, timeout: TimeInterval = 15) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == %@", NSNumber(value: enabled)), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed)
    }


    func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }


    @discardableResult
    func api(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> Any? {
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


    /// The id of the project with this name, created if needed.
    func ensureProject(_ name: String) throws -> Int {
        let projects = try api("GET", "/api/projects") as? [[String: Any]] ?? []
        if let id = projects.first(where: { $0["name"] as? String == name })?["id"] as? Int {
            return id
        }
        let created = try api("POST", "/api/projects", ["name": name]) as? [String: Any]
        return try XCTUnwrap(created?["id"] as? Int)
    }

}
