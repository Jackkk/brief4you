import XCTest
@testable import MyTestApp

/// App and server version labels: GET /api/version, older servers and unreachable servers.
final class VersionTests: XCTestCase {
    private var savedLanguage: AppLanguage!

    override func setUp() {
        savedLanguage = AppLanguage.current
        AppLanguage.current = .english
    }

    override func tearDown() {
        AppLanguage.current = savedLanguage
    }

    private func status(_ code: Int, _ body: String) -> ServerVersionStatus {
        ServerVersionStatus.from(status: code, data: Data(body.utf8))
    }

    func testRenderServerShowsVersionAndRevision() {
        let s = status(200, #"{"version":"1.0.0","commit":"abc1234def","commit_short":"abc1234","commit_source":"render","branch":"main","dirty":null,"repository":"Jackkk/links-app","commit_url":"https://github.com/Jackkk/links-app/commit/abc1234def"}"#)
        XCTAssertEqual(s.label, "Version 1.0.0 · revision abc1234")
    }

    func testUnknownValuesAreNotGuessed() {
        let s = status(200, #"{"version":"unknown","commit":"unknown","commit_short":"unknown","commit_source":"unknown","branch":null,"dirty":null,"repository":null,"commit_url":null}"#)
        XCTAssertEqual(s.label, "Version unknown · revision unknown")
    }

    func testLocalServerWithUncommittedChanges() {
        let s = status(200, #"{"version":"1.0.0","commit":"abc1234def","commit_short":"abc1234","commit_source":"local-git","branch":"main","dirty":true,"repository":null,"commit_url":null}"#)
        XCTAssertEqual(s.label, "Version 1.0.0 · revision abc1234 · uncommitted changes")
    }

    func testOlderServerAndUnreachableServer() {
        XCTAssertEqual(status(404, #"{"detail":"Not Found"}"#), .olderServer)
        XCTAssertEqual(status(200, "<!doctype html><html></html>"), .olderServer)
        XCTAssertEqual(status(502, "Bad gateway"), .unreachable)
        XCTAssertEqual(ServerVersionStatus.olderServer.label, "Version not available (older server)")
        XCTAssertEqual(ServerVersionStatus.unreachable.label, "Couldn't reach the server")
    }

    func testAppVersionComesFromTheBundle() {
        XCTAssertEqual(AppVersion.label, "Version 1.1 (build 2)")
        AppLanguage.current = .french
        XCTAssertEqual(ServerVersionStatus.olderServer.label, "Version non disponible (serveur plus ancien)")
    }
}
