import Foundation

/// ✏️ Edit these two values once, then run the app again from Xcode.
nonisolated enum Config {
    /// Address of your server on Render, e.g. "https://my-links.onrender.com" (no slash at the end).
    static let baseURL = "https://links-app-m5g7.onrender.com"

    /// The secret API key your server expects in the X-API-Key header.
    static let apiKey = "cdfa04bc55030e014b7aa8dc9d9cbb32dce08872b806de98320d95068982d2d5"

    /// A free Render server can take 30–60 seconds to wake up, so wait up to 90 seconds.
    static let requestTimeout: TimeInterval = 90
}
