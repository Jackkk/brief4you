import XCTest
@testable import MyTestApp

/// PDF items (pdf-api-contract.md v1.1): decoding, import request and errors, podcast rules and texts.
final class DocumentModelTests: XCTestCase {
    private var savedLanguage: AppLanguage!

    override func setUp() {
        savedLanguage = AppLanguage.current
        AppLanguage.current = .english
    }

    override func tearDown() {
        AppLanguage.current = savedLanguage
    }

    private func link(_ json: String) throws -> SavedLink {
        try JSONDecoder().decode(SavedLink.self, from: Data(json.utf8))
    }

    private func pdf(layer: String, chars: Int, extra: String = "") throws -> SavedLink {
        try link("""
        {"id": 42, "url": "/api/links/42/document", "title": "Annual report", "source_type": "pdf",
         "video_id": null, "analysis_status": "none", "analysis": null, "project_ids": [3],
         "document": {"filename": "annual-report.pdf", "source_url": null, "size_bytes": 1832211,
                      "page_count": 48, "pages_read": 48, "pages_without_text": 12, "text_chars": \(chars),
                      "text_truncated": false, "analysis_input_truncated": false, "text_layer": "\(layer)",
                      "analysis_mode": null, "analysis_pages_not_covered": 0\(extra)}}
        """)
    }

    // MARK: - Decoding

    func testDecodesPDFItem() throws {
        let item = try pdf(layer: "partial", chars: 154_320)
        XCTAssertTrue(item.isPDF)
        XCTAssertEqual(item.sourceType, .pdf)
        XCTAssertEqual(item.displayName, "Annual report")
        XCTAssertEqual(item.document?.pageCount, 48)
        XCTAssertEqual(item.document?.pagesWithoutText, 12)
        XCTAssertEqual(item.document?.textLayer, "partial")
        XCTAssertNil(item.document?.sourceURL)
        XCTAssertEqual(item.document?.hasText, true)
        XCTAssertEqual(DocumentText.reading(item.document!), "12 pages are scanned images.")
    }

    func testScannedPDFHasNoText() throws {
        let item = try pdf(layer: "none", chars: 0)
        XCTAssertEqual(item.document?.hasText, false)
        XCTAssertEqual(DocumentText.reading(item.document!), "Scanned PDF (page images, no text layer).")
    }

    func testCoverageFieldsAfterTextOnlyAnalysis() throws {
        let item = try link("""
        {"id": 5, "url": "https://example.org/r.pdf", "title": null, "source_type": "pdf",
         "analysis_status": "done", "analysis": {"model": "m", "sections": [{"prompt_id": 1, "title": "Summary", "content": "x"}]},
         "document": {"filename": "r.pdf", "source_url": "https://example.org/r.pdf", "page_count": 240,
                      "pages_read": 200, "text_chars": 300000, "text_truncated": true, "analysis_input_truncated": true,
                      "text_layer": "partial", "analysis_mode": "text", "analysis_pages_not_covered": 80}}
        """)
        XCTAssertEqual(item.displayName, "r.pdf")
        XCTAssertEqual(item.document?.analysisMode, "text")
        XCTAssertEqual(item.document?.analysisPagesNotCovered, 80)
        XCTAssertEqual(item.document?.analysisInputTruncated, true)
        XCTAssertTrue(DocumentText.reading(item.document!)?.contains("Text kept from the first 200 of 240 pages.") == true)
    }

    func testOlderServerItemsStayVideosOrWebLinks() throws {
        let video = try link(#"{"id": 1, "url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "title": "A video"}"#)
        let web = try link(#"{"id": 2, "url": "https://example.com/page", "title": null}"#)
        XCTAssertEqual(video.sourceType, .youtube)
        XCTAssertEqual(web.sourceType, .web)
        XCTAssertFalse(video.isPDF)
        XCTAssertNil(web.document)
        // A document without source_type (lenient) is still a PDF.
        let legacy = try link(#"{"id": 3, "url": "/api/links/3/document", "document": {"filename": "a.pdf"}}"#)
        XCTAssertTrue(legacy.isPDF)
        // Unknown future type: not a PDF, nothing breaks.
        let future = try link(#"{"id": 4, "url": "https://example.com", "source_type": "audio"}"#)
        XCTAssertFalse(future.isPDF)
    }

    // MARK: - Import request and errors

    func testUploadPathEncodesNameAndRepeatsProjects() {
        let path = LinksAPI.uploadPath(filename: "Q1+Q2 report & notes.pdf", projectIDs: ["3", "7"])
        let components = URLComponents(string: "https://example.org" + path)!
        XCTAssertEqual(components.path, "/api/documents")
        XCTAssertFalse(path.contains("+"), "a + would reach the server as a space")
        XCTAssertEqual(components.queryItems?.first { $0.name == "filename" }?.value, "Q1+Q2 report & notes.pdf")
        XCTAssertEqual(components.queryItems?.filter { $0.name == "project_ids" }.map(\.value), ["3", "7"])
        XCTAssertEqual(LinksAPI.uploadPath(filename: "a.pdf", projectIDs: []), "/api/documents?filename=a.pdf")
    }

    private func importError(_ status: Int, _ body: String) -> LinksAPI.APIError? {
        let response = HTTPURLResponse(url: URL(string: "https://example.org")!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!
        do {
            try LinksAPI.checkImport(response, data: Data(body.utf8))
            return nil
        } catch {
            return error as? LinksAPI.APIError
        }
    }

    func testImportErrorsUseServerMessageFirst() {
        XCTAssertEqual(importError(422, #"{"detail": "Ce PDF est protégé.", "code": "pdf_encrypted"}"#),
                       .invalidInput("Ce PDF est protégé."))
        XCTAssertEqual(importError(413, #"{"code": "pdf_too_large"}"#),
                       .server(status: 413, detail: "This PDF is too large for the server."))
        XCTAssertEqual(importError(422, #"{"code": "pdf_encrypted"}"#),
                       .invalidInput("This PDF is protected by a password, so it can't be read. Remove the password and try again."))
        XCTAssertEqual(importError(503, #"{"code": "storage_not_configured"}"#),
                       .server(status: 503, detail: "PDF storage isn't set up on the server yet."))
        XCTAssertNil(importError(201, "{}"))
    }

    func testOlderServerWithoutDocumentsEndpoint() {
        XCTAssertEqual(importError(404, #"{"detail": "Not Found"}"#),
                       .server(status: 404, detail: "This server can't import PDFs yet."))
        XCTAssertEqual(importError(405, #"{"detail": "Method Not Allowed"}"#),
                       .server(status: 405, detail: "This server can't import PDFs yet."))
        // A project that isn't yours is a real 404 with a code: the server's message is kept.
        XCTAssertEqual(importError(404, #"{"detail": "Project not found", "code": "not_found"}"#),
                       .notFound("Project not found"))
    }

    // MARK: - Podcast rules and texts

    func testPodcastUsability() throws {
        XCTAssertTrue((try pdf(layer: "full", chars: 9000)).canFeedPodcast)
        XCTAssertTrue((try pdf(layer: "partial", chars: 9000)).canFeedPodcast)
        XCTAssertFalse((try pdf(layer: "none", chars: 0)).canFeedPodcast)
        let summarisedScan = try link("""
        {"id": 9, "url": "/api/links/9/document", "source_type": "pdf", "analysis_status": "done",
         "analysis": {"model": "m", "sections": [{"prompt_id": 1, "title": "Summary", "content": "x"}]},
         "document": {"filename": "scan.pdf", "text_chars": 0, "text_layer": "none", "analysis_mode": "pages"}}
        """)
        XCTAssertTrue(summarisedScan.canFeedPodcast)
        XCTAssertFalse((try link(#"{"id": 1, "url": "https://youtu.be/a", "analysis_status": "none"}"#)).canFeedPodcast)
    }

    func testMixedSourceTextsInBothLanguages() {
        XCTAssertEqual(SourceText.ticked(videos: 2, documents: 0), "2 videos ticked.")
        XCTAssertEqual(SourceText.ticked(videos: 0, documents: 1), "1 document ticked.")
        XCTAssertEqual(SourceText.ticked(videos: 1, documents: 2), "1 video and 2 documents ticked.")
        AppLanguage.current = .french
        XCTAssertEqual(SourceText.ticked(videos: 2, documents: 0), "2 vidéos cochées.")
        XCTAssertEqual(SourceText.ticked(videos: 1, documents: 2), "1 vidéo et 2 documents cochés.")
        XCTAssertEqual(SourceText.items(videos: 0, documents: 1), "1 document")
    }

    // MARK: - Real backend

    /// Responses recorded from links-app d3ba5ff (fake Gemini, no paid call): the analyses of a mixed PDF
    /// above the page-reading limits, a long scanned PDF and a small mixed PDF read page by page.
    func testDecodesRecordedBackendResponses() throws {
        let mixed = try link(#"{"id": 5, "url": "/api/links/5/document", "title": "mixed-long", "created_at": "2026-12-18T07:29:11Z", "updated_at": "2026-12-18T07:29:11Z", "video_id": null, "language": "en", "analysis_status": "done", "analysis_error": null, "analysis": {"model": "gemini-3.5-flash-lite", "generated_at": "2026-12-18T07:29:17Z", "language": "en", "sections": [{"prompt_id": 1, "title": "Summary", "content": "**Summary** (fake, read from text)\n\n- point one\n- point two"}]}, "project_ids": [1], "source_type": "pdf", "document": {"filename": "mixed-long.pdf", "source_url": null, "size_bytes": 58386, "page_count": 120, "pages_read": 120, "pages_without_text": 60, "text_chars": 28859, "text_truncated": false, "analysis_input_truncated": false, "text_layer": "partial", "analysis_mode": "text", "analysis_pages_not_covered": 60}}"#)
        XCTAssertEqual(mixed.document?.analysisMode, "text")
        XCTAssertEqual(mixed.document?.analysisPagesNotCovered, 60)
        XCTAssertEqual(mixed.analysis?.sections.first?.title, "Summary")
        XCTAssertTrue(mixed.canFeedPodcast)

        let scanned = try link(#"{"id": 6, "url": "/api/links/6/document", "title": "scanned-long", "created_at": "2026-12-18T07:29:11Z", "updated_at": "2026-12-18T07:29:11Z", "video_id": null, "language": "en", "analysis_status": "error", "analysis_error": "This PDF is scanned (no text) and too long to be read page by page (120 pages, 0.0 MB; maximum 100 pages and 14 MB). The file is saved: split it, or export a PDF with selectable text.", "analysis": null, "project_ids": [1], "source_type": "pdf", "document": {"filename": "scanned-long.pdf", "source_url": null, "size_bytes": 27606, "page_count": 120, "pages_read": 120, "pages_without_text": 120, "text_chars": 119, "text_truncated": false, "analysis_input_truncated": false, "text_layer": "none", "analysis_mode": null, "analysis_pages_not_covered": 0}}"#)
        XCTAssertEqual(scanned.analysisStatus, .error)
        XCTAssertEqual(scanned.document?.textLayer, "none")
        XCTAssertTrue(scanned.analysisError?.contains("too long to be read page by page") == true)
        XCTAssertFalse(scanned.canFeedPodcast, "the server lists it in missing_link_ids too")

        let pages = try link(#"{"id": 3, "url": "/api/links/3/document", "title": "mixed-field-notes", "created_at": "2026-12-18T07:29:11Z", "updated_at": "2026-12-18T07:29:11Z", "video_id": null, "language": "en", "analysis_status": "done", "analysis_error": null, "analysis": {"model": "gemini-3.5-flash-lite", "generated_at": "2026-12-18T07:29:17Z", "language": "en", "sections": [{"prompt_id": 1, "title": "Summary", "content": "**Summary** (fake, read from page images)\n\n- point one\n- point two"}]}, "project_ids": [1], "source_type": "pdf", "document": {"filename": "mixed-field-notes.pdf", "source_url": null, "size_bytes": 2239, "page_count": 4, "pages_read": 4, "pages_without_text": 2, "text_chars": 961, "text_truncated": false, "analysis_input_truncated": false, "text_layer": "partial", "analysis_mode": "pages", "analysis_pages_not_covered": 0}}"#)
        XCTAssertEqual(pages.document?.analysisMode, "pages")
        XCTAssertEqual(pages.document?.analysisPagesNotCovered, 0)
        XCTAssertTrue(pages.canFeedPodcast)
    }
}
