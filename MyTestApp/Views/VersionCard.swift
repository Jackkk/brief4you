import SwiftUI

/// "About": this app's version and build, and the version of the server it talks to.
struct VersionCard: View {
    @State private var server: ServerVersionStatus = .checking

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("About"))
                .font(.headline)
            row(L("App"), AppVersion.label, id: "appVersion")
            row(L("Server"), server.label, id: "serverVersion")
            if server == .unreachable {
                Button(L("Check again")) { Task { await load() } }
                    .buttonStyle(.secondary)
                    .accessibilityIdentifier("serverVersionRetry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task { await load() }
    }

    private func row(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.muted)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .textSelection(.enabled)
                .accessibilityIdentifier(id)
        }
    }

    private func load() async {
        server = .checking
        server = await ServerVersionStatus.fetch()
    }
}

/// A one-line version note for screens without the About card (sign-in).
struct VersionFooter: View {
    @State private var server: ServerVersionStatus = .checking

    var body: some View {
        VStack(spacing: 2) {
            Text(L("App: \(AppVersion.label)"))
                .accessibilityIdentifier("appVersion")
            Text(L("Server: \(server.label)"))
                .accessibilityIdentifier("serverVersion")
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .task { server = await ServerVersionStatus.fetch() }
    }
}
