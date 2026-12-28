import XCTest
@testable import Brief4you

/// Decoding and encoding of the Projects contract (projects-api-contract.md).
final class ProjectsModelTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    func testLinkFromOlderServerHasNoProjects() throws {
        let link = try decode(SavedLink.self, #"{"id": 7, "url": "https://example.com", "title": null, "created_at": "2026-12-11T10:30:00Z"}"#)
        XCTAssertEqual(link.id, "7")
        XCTAssertEqual(link.projectIDs, [])
    }

    func testLinkProjectIDsBecomeText() throws {
        let link = try decode(SavedLink.self, #"{"id": 7, "url": "https://example.com", "project_ids": [3, 5]}"#)
        XCTAssertEqual(link.projectIDs, ["3", "5"])
    }

    func testProjectWithOutdatedSummary() throws {
        let project = try decode(Project.self, """
        {"id": 3, "name": "Climate talks", "created_at": "2026-12-11T10:30:00Z", "updated_at": "2026-12-11T10:30:00Z",
         "link_count": 4, "analysed_link_count": 3, "summary_status": "done", "summary_error": null,
         "summary_outdated": true,
         "summary": {"model": "gemini-3.5-flash-lite", "generated_at": "2026-12-11T10:31:02Z", "language": "fr",
                     "content": "## Idées", "link_count": 3, "input_truncated": true}}
        """)
        XCTAssertEqual(project.id, "3")
        XCTAssertEqual(project.linkCount, 4)
        XCTAssertEqual(project.analysedLinkCount, 3)
        XCTAssertTrue(project.summaryOutdated)
        XCTAssertEqual(project.summary?.content, "## Idées")
        XCTAssertEqual(project.summary?.linkCount, 3)
        XCTAssertEqual(project.summary?.inputTruncated, true)
        XCTAssertEqual(project.summary?.generatedAt, ISO8601DateFormatter().date(from: "2026-12-11T10:31:02Z"))
    }

    func testFailedUpdateKeepsThePreviousSummary() throws {
        let project = try decode(Project.self, """
        {"id": 3, "name": "Climate talks", "summary_status": "error", "summary_error": "Gemini is overloaded",
         "summary": {"generated_at": "2026-12-11T10:31:02Z", "content": "Old summary"}}
        """)
        XCTAssertEqual(project.summaryStatus, .error)
        XCTAssertEqual(project.summaryError, "Gemini is overloaded")
        XCTAssertEqual(project.summary?.content, "Old summary")
        XCTAssertFalse(project.summaryOutdated)
    }

    func testProjectWithoutSummary() throws {
        let project = try decode(Project.self, #"{"id": 4, "name": "Empty", "summary_status": "none", "summary": null}"#)
        XCTAssertEqual(project.summaryStatus, .none)
        XCTAssertNil(project.summary)
        XCTAssertEqual(project.linkCount, 0)
    }

    func testIDsAreSentAsNumbersWithoutDuplicates() throws {
        XCTAssertEqual(try encode(["project_ids": JSONID.list(["5", "3", "5"])]), #"{"project_ids":[5,3]}"#)
        XCTAssertEqual(try encode(["link_ids": JSONID.list([String]())]), #"{"link_ids":[]}"#)
    }
}
