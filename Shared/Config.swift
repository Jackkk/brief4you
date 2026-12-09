import Foundation

/// ✏️ Server settings shared by the app and the share extension.
nonisolated enum Config {
    /// Address of your server on Render, e.g. "https://my-links.onrender.com" (no slash at the end).
    static let baseURL = "https://links-app-m5g7.onrender.com"

    /// Temporary: the old shared X-API-Key, used only when nobody has signed in with Google yet.
    /// It will be removed once the Google sign-in is live on the server.
    static let apiKey = "cdfa04bc55030e014b7aa8dc9d9cbb32dce08872b806de98320d95068982d2d5"

    /// Analyzing a video takes 5–15 seconds, and a free Render server can take another
    /// 30–60 seconds to wake up, so wait up to 120 seconds.
    static let requestTimeout: TimeInterval = 120

    /// The custom URL scheme the sign-in page sends you back to (linksapp://auth).
    static let authCallbackScheme = "linksapp"
}
