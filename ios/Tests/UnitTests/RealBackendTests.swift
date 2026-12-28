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

    private struct PodcastTimeout: Error {}

    private func waitForPodcast(_ id: String, until done: (Podcast) -> Bool) async throws -> Podcast {
        let deadline = Date.now.addingTimeInterval(60)
        while Date.now < deadline {
            let podcast = try await LinksAPI.podcast(id: id)
            if done(podcast) { return podcast }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw PodcastTimeout()
    }

    /// The podcast endpoints. The backend is real (routes, worker, budget, storage, MP3); only the voices are
    /// fakes (Tests/real-backend/serve_with_fake_voices.py), so nothing is billed.
    func testPodcastsAgainstRealBackend() async throws {
        let options = try await LinksAPI.podcastOptions()
        XCTAssertTrue(options.canGenerate)
        XCTAssertEqual(options.info(.google)?.available, true)
        XCTAssertEqual(options.info(.fish)?.available, true)
        XCTAssertEqual(options.budget?.capUSD, 50)

        let project = try await LinksAPI.createProject(name: "Podcast check")
        let savedFirst = try await LinksAPI.save("https://www.youtube.com/watch?v=kCc8FmEb1nY", projectIDs: [project.id])
        let first = try XCTUnwrap(savedFirst.link)
        let savedSecond = try await LinksAPI.save("https://www.youtube.com/watch?v=bCz4OMemCcA", projectIDs: [project.id])
        let second = try XCTUnwrap(savedSecond.link)
        let failedURL = "https://www.youtube.com/watch?v=wjZofJX0v4M"
        let library = try await LinksAPI.links()
        let failed = try XCTUnwrap(library.first { $0.url == failedURL })
        _ = try await LinksAPI.addLinks([failed.id], toProject: project.id)

        func request(_ links: [String], _ provider: Podcast.Provider, _ style: Podcast.Style) -> PodcastRequest {
            PodcastRequest(projectID: project.id, linkIDs: links, provider: provider, style: style, minutes: 5, language: "en")
        }

        // A video with neither analysis nor transcript is refused, never silently dropped.
        let refused = try await LinksAPI.estimatePodcast(request([first.id, failed.id], .google, .twoHosts))
        XCTAssertFalse(refused.canGenerate)
        XCTAssertEqual(refused.code, "missing_sources")
        XCTAssertEqual(refused.missingLinkIDs, [failed.id])
        await expectError({ try await LinksAPI.createPodcast(request([failed.id], .google, .narrator)) }) {
            if case .invalidInput = $0 { true } else { false }
        }

        // Estimate, then create: one podcast at a time.
        let google = request([first.id, second.id], .google, .twoHosts)
        let estimate = try await LinksAPI.estimatePodcast(google)
        XCTAssertTrue(estimate.canGenerate)
        XCTAssertTrue(estimate.priceKnown)
        XCTAssertGreaterThan(estimate.estimatedMax ?? 0, 0)
        let created = try await LinksAPI.createPodcast(google)
        XCTAssertTrue(created.isWorking)
        XCTAssertEqual(created.projectID, project.id)
        await expectError({ try await LinksAPI.createPodcast(google) }) {
            if case .conflict = $0 { true } else { false }
        }

        let ready = try await waitForPodcast(created.id) { !$0.isWorking }
        XCTAssertEqual(ready.status, .ready, String(describing: ready.error))
        XCTAssertEqual(ready.title, "Fake voices: what the videos agree on")
        let size = try XCTUnwrap(ready.audio?.sizeBytes)
        XCTAssertGreaterThan(ready.audio?.durationSeconds ?? 0, 1)
        // Costs: an estimate from usage, never presented as the provider's charge.
        XCTAssertNotNil(ready.cost?.usageBased)
        XCTAssertNil(ready.cost?.providerReported)
        XCTAssertFalse(ready.cost?.uncertain ?? true)

        // The app's download (Bearer GET /audio), then a range request like the player's.
        let (file, response) = try await FileDownload.run(try LinksAPI.podcastAudioRequest(id: ready.id)) { _ in }
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), "audio/mpeg")
        let data = try Data(contentsOf: file)
        XCTAssertEqual(data.count, size)
        let saved = try PodcastFiles.store(file, id: ready.id, title: ready.title, fileExtension: "mp3")
        XCTAssertEqual(PodcastFiles.localURL(for: ready.id), saved)
        var ranged = try LinksAPI.podcastAudioRequest(id: ready.id)
        ranged.setValue("bytes=0-99", forHTTPHeaderField: "Range")
        let (part, partResponse) = try await URLSession.shared.data(for: ranged)
        XCTAssertEqual((partResponse as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(part, data.prefix(100))

        // Fish: the first voice request gets no answer. The retry may bill again, so it needs consent.
        let fish = try await LinksAPI.createPodcast(request([first.id], .fish, .narrator))
        let failedJob = try await waitForPodcast(fish.id) { !$0.isWorking }
        XCTAssertEqual(failedJob.status, .failed)
        XCTAssertEqual(failedJob.error?.code, "provider_timeout")
        XCTAssertEqual(failedJob.error?.mayRecharge, true)
        XCTAssertTrue(failedJob.canRetry)
        XCTAssertTrue(failedJob.cost?.uncertain ?? false)
        await expectError({ try await LinksAPI.retryPodcast(id: fish.id, acceptPossibleRecharge: false) }) {
            if case .needsConfirmation = $0 { true } else { false }
        }
        _ = try await LinksAPI.retryPodcast(id: fish.id, acceptPossibleRecharge: true)
        let retried = try await waitForPodcast(fish.id) { !$0.isWorking }
        XCTAssertEqual(retried.status, .ready, String(describing: retried.error))

        // The list (newest first), then delete: the stored audio goes too.
        let list = try await LinksAPI.podcasts().map(\.id)
        XCTAssertEqual(Array(list.prefix(2)), [fish.id, ready.id])
        for id in [fish.id, ready.id] {
            try await LinksAPI.deletePodcast(id: id)
            PodcastFiles.delete(id)
            await expectError({ try await LinksAPI.podcast(id: id) }) {
                if case .notFound = $0 { true } else { false }
            }
        }
        XCTAssertNil(PodcastFiles.localURL(for: ready.id))

        // Admin: the script prompt can be changed and reset.
        let prompt = try await LinksAPI.podcastPrompt()
        XCTAssertTrue(prompt.isDefault)
        let changed = try await LinksAPI.updatePodcastPrompt("Keep it short and friendly.")
        XCTAssertEqual(changed.instruction, "Keep it short and friendly.")
        XCTAssertFalse(changed.isDefault)
        let reset = try await LinksAPI.resetPodcastPrompt()
        XCTAssertTrue(reset.isDefault)
        XCTAssertEqual(reset.instruction, prompt.defaultInstruction)
    }

    /// Thumbnails, chapters (creator, AI, provider error then retry, not a video), display settings and the
    /// chapter prompt. oEmbed, the description, the transcript and Gemini's chapters are local fakes.
    func testMediaAgainstRealBackend() async throws {
        let saved = try await LinksAPI.save(videoA)
        let intro = try XCTUnwrap(saved.link)
        XCTAssertEqual(intro.videoID, "zjkBMFhNj_g")
        let failedURL = "https://www.youtube.com/watch?v=wjZofJX0v4M"

        // The thumbnail and the embedding check are filled in the background, after the list is read.
        var library: [SavedLink] = []
        for _ in 0..<20 {
            library = try await LinksAPI.links()
            if library.first(where: { $0.id == intro.id })?.thumbnailURL != nil,
               library.first(where: { $0.url == failedURL })?.embeddable != nil { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        let filled = try XCTUnwrap(library.first { $0.id == intro.id })
        XCTAssertEqual(filled.thumbnailURL?.absoluteString, "https://i.ytimg.com/vi/zjkBMFhNj_g/hqdefault.jpg")
        XCTAssertEqual(filled.embeddable, true)
        let failed = try XCTUnwrap(library.first { $0.url == failedURL })
        XCTAssertEqual(failed.embeddable, false)
        XCTAssertNil(failed.thumbnailURL)

        // Creator chapters: GET is free and empty at first, POST makes them.
        let before = try await LinksAPI.chapters(linkID: intro.id)
        XCTAssertEqual(before.status, .none)
        let creator = try await LinksAPI.makeChapters(linkID: intro.id)
        XCTAssertEqual(creator.status, .done)
        XCTAssertEqual(creator.source, .creator)
        XCTAssertEqual(creator.chapters.map(\.start), [0, 102, 304])
        XCTAssertEqual(creator.chapters.map(\.title), ["Intro", "What is an LLM", "Training"])
        let again = try await LinksAPI.chapters(linkID: intro.id)
        XCTAssertEqual(again, creator)

        // AI chapters only at real transcript times (the invented 333 is dropped).
        let savedB = try await LinksAPI.save(videoB)
        let other = try XCTUnwrap(savedB.link)
        let ai = try await LinksAPI.makeChapters(linkID: other.id)
        XCTAssertEqual(ai.status, .done)
        XCTAssertEqual(ai.source, .ai)
        XCTAssertEqual(ai.chapters.map(\.start), [0, 180, 400, 700])

        // A provider failure: a 503 the app can retry, then GET shows a retryable error, then a retry works.
        do {
            _ = try await LinksAPI.makeChapters(linkID: failed.id)
            XCTFail("Expected a provider error")
        } catch let error as LinksAPI.ChaptersError {
            guard case .failed(let message) = error else { return XCTFail("Unexpected \(error)") }
            XCTAssertFalse(message.isEmpty)
        }
        let errored = try await LinksAPI.chapters(linkID: failed.id)
        XCTAssertEqual(errored.status, .error)
        XCTAssertTrue(errored.retryable)
        let retried = try await LinksAPI.makeChapters(linkID: failed.id)
        XCTAssertEqual(retried.status, .done)
        XCTAssertEqual(retried.source, .ai)

        // A web page has no chapters, and asking again won't help.
        let savedPage = try await LinksAPI.save("https://example.org/article")
        let page = try XCTUnwrap(savedPage.link)
        do {
            _ = try await LinksAPI.makeChapters(linkID: page.id)
            XCTFail("Expected not_a_video")
        } catch LinksAPI.ChaptersError.refused {
        }

        // Display settings: anyone reads them, the admin changes and resets them; out of range is refused.
        let standard = await LinksAPI.displaySettings()
        XCTAssertEqual(standard.defaultLayout, .thumbnails)
        XCTAssertEqual(standard.listThumbnailWidth, 120)
        XCTAssertEqual(standard.galleryCardMinWidth, 280)
        XCTAssertTrue(standard.isDefault)
        let changed = try await LinksAPI.saveDisplaySettings(.init(defaultLayout: .gallery, listThumbnailWidth: 90,
                                                                   galleryCardMinWidth: 320))
        XCTAssertEqual(changed.defaultLayout, .gallery)
        XCTAssertEqual(changed.listThumbnailWidth, 90)
        XCTAssertFalse(changed.isDefault)
        let read = await LinksAPI.displaySettings()
        XCTAssertEqual(read.galleryCardMinWidth, 320)
        do {
            _ = try await LinksAPI.saveDisplaySettings(.init(defaultLayout: .list, listThumbnailWidth: 500,
                                                             galleryCardMinWidth: 280))
            XCTFail("Expected out of range to be refused")
        } catch {}
        let reset = try await LinksAPI.resetDisplaySettings()
        XCTAssertTrue(reset.isDefault)
        XCTAssertEqual(reset.defaultLayout, .thumbnails)

        // Chapter prompt (admin).
        let maybePrompt = try await LinksAPI.chapterPrompt()
        let prompt = try XCTUnwrap(maybePrompt)
        XCTAssertTrue(prompt.isDefault)
        let updated = try await LinksAPI.updateChapterPrompt("Short chapter titles, please.")
        XCTAssertEqual(updated.instruction, "Short chapter titles, please.")
        let back = try await LinksAPI.resetChapterPrompt()
        XCTAssertTrue(back.isDefault)

        for id in [intro.id, other.id, page.id] { try await LinksAPI.deleteLink(id: id) }
    }
}
