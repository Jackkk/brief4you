import XCTest
@testable import MyTestApp

/// Player & chapters contract v1.0: link media fields, chapters, display settings and times.
final class MediaTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // MARK: - Link media fields

    func testVideoLinkMediaFields() throws {
        let link = try decode(SavedLink.self, """
        {"id": 7, "url": "https://www.youtube.com/watch?v=zjkBMFhNj_g", "title": "Intro",
         "video_id": "zjkBMFhNj_g", "analysis_status": "done",
         "thumbnail_url": "https://i.ytimg.com/vi/zjkBMFhNj_g/hqdefault.jpg",
         "duration_seconds": 3588, "embeddable": false}
        """)
        XCTAssertTrue(link.isVideo)
        XCTAssertEqual(link.videoID, "zjkBMFhNj_g")
        XCTAssertEqual(link.thumbnailURL?.absoluteString, "https://i.ytimg.com/vi/zjkBMFhNj_g/hqdefault.jpg")
        XCTAssertEqual(link.durationSeconds, 3588)
        XCTAssertEqual(link.embeddable, false)
        XCTAssertEqual(link.youTubeURL(at: 125)?.absoluteString, "https://www.youtube.com/watch?v=zjkBMFhNj_g&t=125s")
        XCTAssertEqual(link.youTubeURL()?.absoluteString, "https://www.youtube.com/watch?v=zjkBMFhNj_g")
    }

    func testOlderServerWithoutMediaFields() throws {
        let link = try decode(SavedLink.self, """
        {"id": 8, "url": "https://youtu.be/aircAruvnKk?si=abc", "title": null, "analysis_status": "none"}
        """)
        XCTAssertTrue(link.isVideo, "the video id comes from the address")
        XCTAssertEqual(link.videoID, "aircAruvnKk")
        XCTAssertNil(link.thumbnailURL)
        XCTAssertNil(link.durationSeconds)
        XCTAssertNil(link.embeddable)
    }

    func testThumbnailOnlyFromYouTubeImageServers() throws {
        for address in ["http://i.ytimg.com/vi/x/hqdefault.jpg", "https://evil.example/x.jpg", "javascript:alert(1)", ""] {
            let link = try decode(SavedLink.self, """
            {"id": 9, "url": "https://www.youtube.com/watch?v=zjkBMFhNj_g", "thumbnail_url": "\(address)"}
            """)
            XCTAssertNil(link.thumbnailURL, address)
        }
        let image = try decode(SavedLink.self, """
        {"id": 9, "url": "https://www.youtube.com/watch?v=zjkBMFhNj_g", "thumbnail_url": "https://img.youtube.com/vi/zjkBMFhNj_g/0.jpg"}
        """)
        XCTAssertNotNil(image.thumbnailURL)
    }

    func testPDFAndWebPagesAreNotVideos() throws {
        let pdf = try decode(SavedLink.self, """
        {"id": 10, "url": "/api/links/10/document", "source_type": "pdf", "video_id": "zjkBMFhNj_g",
         "document": {"filename": "a.pdf", "page_count": 2}}
        """)
        XCTAssertFalse(pdf.isVideo)
        XCTAssertNil(pdf.videoID)
        let page = try decode(SavedLink.self, #"{"id": 11, "url": "https://developer.apple.com/documentation/swiftui"}"#)
        XCTAssertFalse(page.isVideo)
        XCTAssertFalse(page.isPDF)
    }

    // MARK: - Chapters

    func testChaptersAreSortedAndCleaned() throws {
        let chapters = try decode(VideoChapters.self, """
        {"status": "done", "source": "ai", "video_duration_seconds": 1107, "retryable": false, "message": "  ",
         "chapters": [{"start_seconds": 402, "title": "Edges"}, {"start_seconds": 0, "title": "Intro"},
                      {"start_seconds": 402, "title": "Duplicate"}, {"start_seconds": 650, "title": ""},
                      {"start_seconds": 174.9, "title": "Layers"}]}
        """)
        XCTAssertEqual(chapters.status, .done)
        XCTAssertEqual(chapters.source, .ai)
        XCTAssertEqual(chapters.chapters.map(\.start), [0, 174, 402])
        XCTAssertEqual(chapters.chapters.map(\.title), ["Intro", "Layers", "Edges"])
        XCTAssertNil(chapters.message)
        XCTAssertEqual(chapters.current(at: 0)?.title, "Intro")
        XCTAssertEqual(chapters.current(at: 300)?.title, "Layers")
        XCTAssertEqual(chapters.current(at: 5000)?.title, "Edges")
        XCTAssertEqual(chapters.end(of: chapters.chapters[0]), 174)
        XCTAssertEqual(chapters.end(of: chapters.chapters[2]), 1107, "the last one ends with the video")
    }

    func testChapterStatuses() throws {
        let failed = try decode(VideoChapters.self, """
        {"status": "error", "code": "provider_timeout", "retryable": true, "message": "Try again.", "chapters": []}
        """)
        XCTAssertEqual(failed.status, .error)
        XCTAssertTrue(failed.retryable)
        XCTAssertEqual(failed.code, "provider_timeout")
        XCTAssertEqual(failed.message, "Try again.")

        let unavailable = try decode(VideoChapters.self, """
        {"status": "unavailable", "code": "no_captions", "chapters": [{"start_seconds": 0, "title": "Ignored"}]}
        """)
        XCTAssertEqual(unavailable.status, .unavailable)
        XCTAssertTrue(unavailable.chapters.isEmpty)
        XCTAssertFalse(unavailable.retryable)

        let unknown = try decode(VideoChapters.self, #"{"status": "brand-new", "chapters": []}"#)
        XCTAssertEqual(unknown.status, .none)
    }

    func testClock() {
        XCTAssertEqual(TimeText.clock(0), "0:00")
        XCTAssertEqual(TimeText.clock(245), "4:05")
        XCTAssertEqual(TimeText.clock(3729), "1:02:09")
        XCTAssertEqual(TimeText.clock(-3), "0:00")
    }

    // MARK: - Display settings

    func testDisplaySettingsAreClampedAndFallBack() throws {
        let saved = try decode(DisplaySettings.self, """
        {"default_library_view": "gallery", "list_thumbnail_width": 20, "gallery_card_min_width": 900,
         "thumbnail_aspect_ratio": "16:9", "is_default": false, "updated_at": "2026-12-18T10:00:00Z"}
        """)
        XCTAssertEqual(saved.defaultLayout, .gallery)
        XCTAssertEqual(saved.listThumbnailWidth, 60)
        XCTAssertEqual(saved.galleryCardMinWidth, 480)
        XCTAssertFalse(saved.isDefault)
        XCTAssertNotNil(saved.updatedAt)

        let odd = try decode(DisplaySettings.self, #"{"default_library_view": "mosaic"}"#)
        XCTAssertEqual(odd, DisplaySettings.standard)
        XCTAssertEqual(odd.defaultLayout, .thumbnails)
        XCTAssertEqual(odd.listThumbnailWidth, 120)
        XCTAssertEqual(odd.galleryCardMinWidth, 280)
    }

    func testDisplayChangesUseServerNames() throws {
        let changes = DisplaySettings.Changes(defaultLayout: .list, listThumbnailWidth: 90, galleryCardMinWidth: 200)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(changes)) as? [String: Any])
        XCTAssertEqual(json["default_library_view"] as? String, "list")
        XCTAssertEqual(json["list_thumbnail_width"] as? Int, 90)
        XCTAssertEqual(json["gallery_card_min_width"] as? Int, 200)
        XCTAssertEqual(json.count, 3)
    }
}
