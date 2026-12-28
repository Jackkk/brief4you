import Foundation

/// ✏️ Server settings shared by the app and the share extension.
nonisolated enum Config {
    /// Address of your server on Render, e.g. "https://my-links.onrender.com" (no slash at the end).
    static let baseURL = "https://links-app-m5g7.onrender.com"

    /// Analyzing a video takes 5–15 seconds, and a free Render server can take another
    /// 30–60 seconds to wake up, so wait up to 120 seconds.
    static let requestTimeout: TimeInterval = 120

    /// The custom URL scheme the sign-in page sends you back to (linksapp://auth).
    static let authCallbackScheme = "linksapp"
}
