import SwiftUI
import WebKit

/// Drives the official YouTube embedded player (IFrame Player API) shown in a web view.
/// The player keeps YouTube's own controls, branding and ads; the app only asks it to jump to a chapter.
@MainActor
@Observable
final class YouTubePlayerController {
    enum State: Equatable {
        case loading
        case ready
        case failed(String)
    }

    let videoID: String
    private(set) var state: State = .loading
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false
    /// A chapter tapped before the player was ready: played as soon as it is.
    private var pendingSeek: Int?
    fileprivate weak var webView: WKWebView?
    private var loadTimeout: Task<Void, Never>?

    init(videoID: String) {
        self.videoID = videoID
    }

    /// Jumps to this time and plays.
    func seek(to seconds: Int) {
        currentTime = Double(seconds)
        guard state == .ready, let webView else {
            pendingSeek = seconds
            return
        }
        webView.evaluateJavaScript("seekTo(\(max(0, seconds)))")
    }

    func pause() {
        webView?.evaluateJavaScript("pauseVideo()")
    }

    func reload() {
        state = .loading
        startTimeout()
        webView?.loadHTMLString(Self.html(videoID: videoID), baseURL: Self.origin)
    }

    fileprivate func startTimeout() {
        loadTimeout?.cancel()
        loadTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, let self, self.state == .loading else { return }
            self.state = .failed(L("The YouTube player couldn't be loaded. Check your connection and try again."))
        }
    }

    fileprivate func received(_ body: Any) {
        guard let message = body as? [String: Any], let event = message["event"] as? String else { return }
        switch event {
        case "ready":
            loadTimeout?.cancel()
            state = .ready
            if let seconds = pendingSeek {
                pendingSeek = nil
                seek(to: seconds)
            }
        case "time":
            if let time = message["value"] as? Double, time.isFinite { currentTime = time }
        case "state":
            // 1 = playing, 3 = buffering.
            let value = message["value"] as? Int ?? -1
            isPlaying = value == 1 || value == 3
        case "error":
            loadTimeout?.cancel()
            state = .failed(Self.errorText(message["value"] as? Int))
        case "apiError":
            loadTimeout?.cancel()
            state = .failed(L("The YouTube player couldn't be loaded. Check your connection and try again."))
        default:
            break
        }
    }

    fileprivate func pageFailed() {
        loadTimeout?.cancel()
        state = .failed(L("The YouTube player couldn't be loaded. Check your connection and try again."))
    }

    /// The player's error codes (developers.google.com/youtube/iframe_api_reference#onError).
    static func errorText(_ code: Int?) -> String {
        switch code {
        case 100:
            L("This video can't be found: it was removed or made private.")
        case 101, 150:
            L("The owner of this video doesn't allow it to be played in other apps. Open it in YouTube.")
        default:
            L("This video can't be played here. Open it in YouTube.")
        }
    }

    /// YouTube asks embedding apps to identify themselves (Referer and `origin`): https://<bundle id>.
    static var origin: URL {
        let id = (Bundle.main.bundleIdentifier ?? "app.brief4you").lowercased()
        return URL(string: "https://\(id)") ?? URL(string: "https://app.brief4you")!
    }

    static func html(videoID: String) -> String {
        let safeID = String(videoID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(20))
        let origin = Self.origin.absoluteString
        return """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>html,body{margin:0;padding:0;height:100%;background:#000;overflow:hidden}
        #player{position:absolute;top:0;left:0;width:100%;height:100%}</style>
        </head><body>
        <div id="player"></div>
        <script>
        var player;
        function post(m){ try { window.webkit.messageHandlers.youtube.postMessage(m); } catch (e) {} }
        function onYouTubeIframeAPIReady() {
          player = new YT.Player('player', {
            videoId: '\(safeID)',
            host: 'https://www.youtube-nocookie.com',
            playerVars: { playsinline: 1, rel: 0, enablejsapi: 1, origin: '\(origin)' },
            events: {
              onReady: function () { post({event: 'ready'}); },
              onStateChange: function (e) { post({event: 'state', value: e.data}); },
              onError: function (e) { post({event: 'error', value: e.data}); }
            }
          });
          setInterval(function () {
            if (player && player.getCurrentTime) { post({event: 'time', value: player.getCurrentTime() || 0}); }
          }, 1000);
        }
        function seekTo(s) { if (player && player.seekTo) { player.seekTo(s, true); player.playVideo(); } }
        function pauseVideo() { if (player && player.pauseVideo) { player.pauseVideo(); } }
        </script>
        \(apiScript)
        </body></html>
        """
    }

    /// YouTube's player script. UI tests use a small stand-in instead, so they don't need the internet.
    private static var apiScript: String {
        #if DEBUG
        if ProcessInfo.processInfo.environment["UITEST_FAKE_YOUTUBE"] == "1" {
            return """
            <script>
            window.YT = { Player: function (id, o) {
              var t = 0;
              document.getElementById(id).innerHTML = '<div style="color:#fff;font:15px -apple-system;padding:16px">Test player · ' + o.videoId + '</div>';
              this.getCurrentTime = function () { return t; };
              this.seekTo = function (s) { t = s; };
              this.playVideo = function () { o.events.onStateChange({data: 1}); };
              this.pauseVideo = function () {};
              setTimeout(function () {
                if (o.videoId.indexOf('noembed') === 0) { o.events.onError({data: 150}); } else { o.events.onReady({}); }
              }, 300);
            } };
            onYouTubeIframeAPIReady();
            </script>
            """
        }
        #endif
        return #"<script src="https://www.youtube.com/iframe_api" onerror="post({event: 'apiError'})"></script>"#
    }
}

/// The web view with the YouTube player.
struct YouTubePlayerView: UIViewRepresentable {
    let controller: YouTubePlayerController

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // Tapping a chapter starts the video, so playback mustn't wait for a tap inside the player.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        // Nothing is kept between views (no cookies or cache on disk).
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "youtube")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.scrollView.isScrollEnabled = false
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.accessibilityIdentifier = "youtubePlayer"
        controller.webView = webView
        controller.reload()
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.evaluateJavaScript("pauseVideo()")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "youtube")
        webView.stopLoading()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let controller: YouTubePlayerController

        init(controller: YouTubePlayerController) {
            self.controller = controller
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            controller.received(message.body)
        }

        /// Links inside the player (the YouTube logo, the title, "Watch on YouTube") open in YouTube or Safari.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                await UIApplication.shared.open(url)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                UIApplication.shared.open(url)
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            controller.pageFailed()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            controller.pageFailed()
        }
    }
}
