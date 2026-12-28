import XCTest

/// Profile > About shows the app's version and the server's (mock: 1.0.0, revision abc1234).
final class VersionUITests: MockUITestCase {
    func testProfileShowsAppAndServerVersions() throws {
        let app = launchSignedIn()
        app.buttons["tab-profile"].tap()
        let appVersion = app.staticTexts["appVersion"]
        XCTAssertTrue(appVersion.waitForExistence(timeout: 15))
        XCTAssertEqual(appVersion.label, "Version 1.1 (build 2)")
        let server = app.staticTexts["serverVersion"]
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        let known = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'abc1234'"), object: server)
        XCTAssertEqual(XCTWaiter().wait(for: [known], timeout: 20), .completed)
        app.swipeUp()
        screenshot(app, "version-01-profile-about")
    }
}
