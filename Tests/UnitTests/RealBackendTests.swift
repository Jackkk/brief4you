import XCTest
@testable import MyTestApp

/// Runs the app's real LinksAPI against a real local links-app backend (see Tests/run-real-backend-check.sh).
/// Skipped unless REAL_BACKEND_URL is set, so the normal mock run never touches a server.
final class RealBackendTests: XCTestCase {
    private let videoA = "https://www.youtube.com/watch?v=zjkBMFhNj_g"
    private let videoB = "https://www.youtube.com/watch?v=aircAruvnKk"

    override func setUpWithError() throws {
        guard let url = ProcessInfo.processInfo.environment["REAL_BACKEND_URL"], !url.isEmpty else {
            throw XCTSkip("REAL_BACKEND_URL not set: real-backend check skipped.")
        }
        AppGroup.defaults.set(url, forKey: "apiBaseURL")
    }

    override func tearDown() {
        AppGroup.defaults.removeObject(forKey: "apiBaseURL")
    }

    private func expectError(_ body: () async throws -> some Any, file: StaticString = #filePath, line: UInt = #line,
                             _ check: (LinksAPI.APIError) -> Bool) async {
        do {
            _ = try await body()
            XCTFail("Expected an error", file: file, line: line)
        } catch let error as LinksAPI.APIError {
            XCTAssertTrue(check(error), "Unexpected error \(error)", file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }

    func testProjectsFlowAgainstRealBackend() async throws {
        // Create, and a duplicate name is refused.
        let research = try await LinksAPI.createProject(name: "Research")
        let later = try await LinksAPI.createProject(name: "Watch later")
        await expectError({ try await LinksAPI.createProject(name: "Research") }) {
            if case .conflict = $0 { true } else { false }
        }

        // Saving with a project assigns it; the cached analysis comes back with the link.
        let first = try await LinksAPI.save(videoA, projectIDs: [research.id])
        XCTAssertTrue(first.isNew)
        let linkA = try XCTUnwrap(first.link)
        XCTAssertEqual(linkA.projectIDs, [research.id])
        XCTAssertEqual(linkA.analysisStatus, .done)
        XCTAssertFalse(linkA.analysis?.sections.isEmpty ?? true)

        // Sharing the same video again with another project adds, never removes.
        let again = try await LinksAPI.save(videoA, projectIDs: [later.id])
        XCTAssertFalse(again.isNew)
        XCTAssertEqual(Set(again.link?.projectIDs ?? []), [research.id, later.id])

        // The share extension's path: per-project add is additive and idempotent.
        _ = try await LinksAPI.addLinks([linkA.id], toProject: later.id)
        let afterAdd = try await LinksAPI.links().first { $0.id == linkA.id }
        XCTAssertEqual(Set(afterAdd?.projectIDs ?? []), [research.id, later.id])

        // Unassigned save, then the edit sheet's replace.
        let savedB = try await LinksAPI.save(videoB)
        let linkB = try XCTUnwrap(savedB.link)
        XCTAssertEqual(linkB.projectIDs, [])
        let replaced = try await LinksAPI.setProjects(linkID: linkA.id, projectIDs: [research.id])
        XCTAssertEqual(replaced.projectIDs, [research.id])

        // Unknown ids: 404 and nothing changes.
        await expectError({ try await LinksAPI.addLinks([linkB.id, "999999"], toProject: research.id) }) {
            if case .notFound = $0 { true } else { false }
        }
        var project = try await LinksAPI.project(id: research.id)
        XCTAssertEqual(project.linkCount, 1)

        project = try await LinksAPI.addLinks([linkB.id], toProject: research.id)
        XCTAssertEqual(project.linkCount, 2)
        XCTAssertEqual(project.analysedLinkCount, 2)
        XCTAssertNil(project.summary)

        // Empty project: 400 with the server's explanation.
        await expectError({ try await LinksAPI.generateSummary(projectID: later.id) }) {
            if case .invalidInput(let detail) = $0 { detail?.isEmpty == false } else { false }
        }
        // The local server has no Gemini key, so this is the contract's LLM-failure path: 200 with status error.
        project = try await LinksAPI.generateSummary(projectID: research.id)
        XCTAssertEqual(project.summaryStatus, .error)
        XCTAssertFalse(project.summaryError?.isEmpty ?? true)

        // Remove, rename, then delete: the videos stay in the library.
        try await LinksAPI.removeLink(linkB.id, fromProject: research.id)
        project = try await LinksAPI.project(id: research.id)
        XCTAssertEqual(project.linkCount, 1)
        project = try await LinksAPI.renameProject(id: research.id, name: "Deep dive")
        XCTAssertEqual(project.name, "Deep dive")
        try await LinksAPI.deleteProject(id: research.id)
        await expectError({ try await LinksAPI.project(id: research.id) }) {
            if case .notFound = $0 { true } else { false }
        }
        let library = try await LinksAPI.links()
        XCTAssertTrue(Set(library.map(\.id)).isSuperset(of: [linkA.id, linkB.id]))
        XCTAssertEqual(library.first { $0.id == linkA.id }?.projectIDs, [])
        let remaining = try await LinksAPI.projects().map(\.name)
        XCTAssertTrue(remaining.contains("Watch later"))
        XCTAssertFalse(remaining.contains("Deep dive"))
    }

    /// The share sheet's single call: POST /api/links/{id}/projects.
    func testAtomicAddToSeveralProjects() async throws {
        // Seeded by the script: a saved video whose analysis failed.
        let failedURL = "https://www.youtube.com/watch?v=wjZofJX0v4M"
        let library = try await LinksAPI.links()
        let failed = try XCTUnwrap(library.first { $0.url == failedURL })
        XCTAssertEqual(failed.analysisStatus, .error)
        XCTAssertEqual(failed.analysisError, "Seeded failure")
        let podcasts = try await LinksAPI.createProject(name: "Podcasts")
        let talks = try await LinksAPI.createProject(name: "Talks")

        // One unknown target: 404 and nothing is written, not even the valid project.
        await expectError({ try await LinksAPI.addProjects(linkID: failed.id, projectIDs: [podcasts.id, "999999"]) }) {
            if case .notFound = $0 { true } else { false }
        }
        var current = try await LinksAPI.links().first { $0.id == failed.id }
        XCTAssertEqual(current?.projectIDs, [])
        let untouched = try await LinksAPI.project(id: podcasts.id)
        XCTAssertEqual(untouched.linkCount, 0)

        // Both at once, then again with one of them plus nothing: additive and idempotent.
        var link = try await LinksAPI.addProjects(linkID: failed.id, projectIDs: [talks.id, podcasts.id])
        XCTAssertEqual(Set(link.projectIDs), [podcasts.id, talks.id])
        link = try await LinksAPI.addProjects(linkID: failed.id, projectIDs: [podcasts.id])
        XCTAssertEqual(Set(link.projectIDs), [podcasts.id, talks.id])
        link = try await LinksAPI.addProjects(linkID: failed.id, projectIDs: [])
        XCTAssertEqual(Set(link.projectIDs), [podcasts.id, talks.id])

        // The failed analysis was not re-run (a re-run would replace the seeded error).
        XCTAssertEqual(link.analysisStatus, .error)
        XCTAssertEqual(link.analysisError, "Seeded failure")
        current = try await LinksAPI.links().first { $0.id == failed.id }
        XCTAssertEqual(current?.analysisError, "Seeded failure")

        await expectError({ try await LinksAPI.addProjects(linkID: "999999", projectIDs: [podcasts.id]) }) {
            if case .notFound = $0 { true } else { false }
        }
    }
}
