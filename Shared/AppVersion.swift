import Foundation

/// The installed app's version and build, from the standard bundle keys.
/// Set them in Xcode: target > General > Identity (Version = MARKETING_VERSION, Build = CURRENT_PROJECT_VERSION).
enum AppVersion {
    static var version: String { info("CFBundleShortVersionString") }
    static var build: String { info("CFBundleVersion") }

    /// "Version 1.1 (build 2)"
    static var label: String { L("Version \(version) (build \(build))") }

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
    }
}

/// What `GET /api/version` reports about the running server (no sign-in needed).
struct ServerVersion: Decodable, Equatable, Sendable {
    let version: String
    let commitShort: String?
    let commitSource: String?
    let dirty: Bool?

    enum CodingKeys: String, CodingKey {
        case version, dirty
        case commitShort = "commit_short"
        case commitSource = "commit_source"
    }

    /// "Version 1.0.0 · revision abc1234", saying "unknown" rather than guessing.
    var label: String {
        let number = version == "unknown" ? L("unknown") : version
        var parts = [L("Version \(number)")]
        if let commit = commitShort, commit != "unknown", !commit.isEmpty {
            parts.append(L("revision \(commit)"))
        } else {
            parts.append(L("revision unknown"))
        }
        if dirty == true { parts.append(L("uncommitted changes")) }
        return parts.joined(separator: " · ")
    }
}

enum ServerVersionStatus: Equatable, Sendable {
    case checking
    case known(ServerVersion)
    /// The server answered but has no version endpoint (deployed before it existed).
    case olderServer
    case unreachable

    var label: String {
        switch self {
        case .checking: L("Checking…")
        case .known(let version): version.label
        case .olderServer: L("Version not available (older server)")
        case .unreachable: L("Couldn't reach the server")
        }
    }

    /// Maps the answer of `GET /api/version`.
    static func from(status: Int, data: Data) -> ServerVersionStatus {
        if (200...299).contains(status), let version = try? JSONDecoder().decode(ServerVersion.self, from: data) {
            return .known(version)
        }
        // 404, or the web app's HTML page for unknown paths, or JSON without "version".
        return status == 404 || (200...299).contains(status) ? .olderServer : .unreachable
    }

    static func fetch() async -> ServerVersionStatus {
        guard let request = try? LinksAPI.makeRequest("GET", "/api/version", authenticated: false) else { return .unreachable }
        var shortRequest = request
        shortRequest.timeoutInterval = 75  // the free server can take up to a minute to wake up
        guard let (data, response) = try? await URLSession.shared.data(for: shortRequest),
              let http = response as? HTTPURLResponse else { return .unreachable }
        return from(status: http.statusCode, data: data)
    }
}
