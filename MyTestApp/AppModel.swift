import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import SwiftUI

/// Who is signed in, their profile and the UI language. Shared by every screen of the app.
@MainActor
@Observable
final class AppModel {
    enum Phase { case loading, signedOut, signedIn }

    private(set) var phase: Phase = .loading
    private(set) var me: Me?
    private(set) var language: AppLanguage = AppLanguage.current
    private(set) var isSigningIn = false
    /// Shown on the sign-in screen (failed sign-in, or session expired).
    var signInMessage: String?

    /// Kept here (not in the views) so they survive the rebuild when the language changes.
    var page: MainView.Page = .links
    private(set) var library = LibraryModel()
    private(set) var prompts = PromptsModel()
    private(set) var projects = ProjectsModel()
    private(set) var podcasts = PodcastModel()
    private(set) var rss = RssModel()
    /// Kept for the whole session so a podcast keeps playing while moving between tabs.
    let player = PodcastPlayer()
    /// Pending video ID when opened via `linksapp://video/<id>` before sign-in finishes loading.
    private var pendingVideoLinkID: String?

    var isAdmin: Bool { me?.isAdmin ?? false }

    /// At launch: if a token is saved, load the profile; otherwise show the sign-in screen.
    func start() async {
        guard TokenStore.token != nil else {
            phase = .signedOut
            return
        }
        phase = .signedIn
        await refreshProfile()
        await rss.refreshMessages()
        await openPendingVideoIfNeeded()
    }

    /// Handles deep links from the Share Extension (e.g., `linksapp://video/<linkID>`).
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == Config.authCallbackScheme.lowercased(),
              url.host?.lowercased() == "video" else { return }
        let linkID = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !linkID.isEmpty else { return }
        pendingVideoLinkID = linkID
        if phase == .signedIn {
            Task { await openPendingVideoIfNeeded() }
        }
    }

    private func openPendingVideoIfNeeded() async {
        guard let linkID = pendingVideoLinkID, phase == .signedIn else { return }
        page = .links
        if !library.hasLoaded || !library.links.contains(where: { $0.id == linkID }) {
            await library.load(self)
        }
        if let link = library.links.first(where: { $0.id == linkID }) {
            pendingVideoLinkID = nil
            library.open(link)
        }
    }

    /// Reloads the profile (language, admin, daily usage). Errors other than 401 are ignored:
    /// the screens show their own errors.
    func refreshProfile() async {
        do {
            apply(try await LinksAPI.me())
        } catch {
            _ = handle(error)
        }
    }

    /// Opens the web sign-in page (Google) in a secure browser sheet, then trades the
    /// one-time code it returns for a long-lived token (OAuth "code + PKCE" flow).
    func signIn(using session: WebAuthenticationSession) async {
        isSigningIn = true
        signInMessage = nil
        defer { isSigningIn = false }

        let verifier = Self.randomURLSafeString(bytes: 32)
        let state = Self.randomURLSafeString(bytes: 16)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded

        guard var components = URLComponents(string: LinksAPI.baseURL + "/mobile-login") else {
            signInMessage = LinksAPI.APIError.badBaseURL.localizedDescription
            return
        }
        components.queryItems = [
            URLQueryItem(name: "redirect_uri", value: "\(Config.authCallbackScheme)://auth"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let loginURL = components.url else { return }

        do {
            let callback = try await session.authenticate(
                using: loginURL,
                callbackURLScheme: Config.authCallbackScheme,
                preferredBrowserSession: .shared
            )
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            // Servers often encode spaces as "+" (form encoding), which URLComponents keeps as is.
            func value(_ name: String) -> String? {
                items.first { $0.name == name }?.value?.replacingOccurrences(of: "+", with: " ")
            }

            guard value("state") == state else {
                signInMessage = L("Sign-in failed: the answer didn't match the request. Please try again.")
                return
            }
            if let error = value("error") {
                signInMessage = L("Sign-in failed: \(value("error_description") ?? error)")
                return
            }
            guard let code = value("code") else {
                signInMessage = L("Sign-in failed: no code received. Please try again.")
                return
            }

            let response = try await LinksAPI.exchange(code: code, verifier: verifier)
            guard TokenStore.save(response.token) else {
                signInMessage = L("Couldn't save your session on this iPhone. Please try again.")
                return
            }
            if let user = response.user {
                apply(user)
            } else {
                apply(try await LinksAPI.me())
            }
            phase = .signedIn
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // The user closed the sign-in sheet: nothing to report.
        } catch {
            TokenStore.delete()
            signInMessage = L("Sign-in failed: \(LinksAPI.message(for: error))")
        }
    }

    func signOut() async {
        try? await LinksAPI.logout()
        endSession(message: nil)
    }

    /// Permanently deletes the user's account and private data on the server, then clears local session.
    func deleteAccount() async -> String? {
        do {
            try await LinksAPI.deleteAccount()
            endSession(message: nil)
            return nil
        } catch {
            return LinksAPI.message(for: error)
        }
    }

    /// Changes the language of the app (and of future analyses on the server).
    func setLanguage(_ newValue: AppLanguage) async -> String? {
        let previous = language
        setLocalLanguage(newValue)
        do {
            apply(try await LinksAPI.updateLanguage(newValue))
            return nil
        } catch {
            setLocalLanguage(previous)
            return handle(error)
        }
    }

    /// Returns a message to show for this error. A 401 signs out: the token is no longer valid.
    func handle(_ error: Error) -> String {
        if let apiError = error as? LinksAPI.APIError, apiError == .unauthorized || apiError == .signedOut {
            endSession(message: L("Your session has expired. Please sign in again."))
        }
        return LinksAPI.message(for: error)
    }

    private func endSession(message: String?) {
        TokenStore.delete()
        me = nil
        library = LibraryModel()
        prompts = PromptsModel()
        projects = ProjectsModel()
        podcasts.stopPolling()
        podcasts = PodcastModel()
        player.stop()
        page = .links
        signInMessage = message
        phase = .signedOut
    }

    private func apply(_ user: Me) {
        me = user
        setLocalLanguage(user.language)
    }

    private func setLocalLanguage(_ newValue: AppLanguage) {
        AppLanguage.current = newValue
        language = newValue
    }

    private static func randomURLSafeString(bytes count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URLEncoded
    }
}

private extension Data {
    /// Base64 without padding, with - and _ instead of + and / (RFC 7636).
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
