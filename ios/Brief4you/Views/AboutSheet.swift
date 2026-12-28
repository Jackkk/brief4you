import SwiftUI

/// Compact "About" sheet opened from the user icon menu: long wordmark logo, configurable pitch,
/// and the current app & server versions (never truncated).
struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var server: ServerVersionStatus = .checking
    @State private var pitchOverride: String?

    private var pitchText: String {
        if let pitchOverride, !pitchOverride.isEmpty {
            return pitchOverride
        }
        return L("Turn YouTube videos, articles, PDFs, and feeds into concise AI briefs and ready-to-listen podcasts.")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image("BrandWordmark")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 44)
                        .accessibilityLabel("Brief4you")
                        .padding(.top, 8)

                    Text(pitchText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("aboutPitchText")

                    VStack(alignment: .leading, spacing: 10) {
                        versionRow(L("App"), AppVersion.label, id: "aboutAppVersion")
                        Divider().overlay(Theme.border)
                        versionRow(L("Server"), server.label, id: "aboutServerVersion")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))

                    Button(L("Close")) { dismiss() }
                        .buttonStyle(.primary)
                        .frame(maxWidth: 160)
                        .accessibilityIdentifier("aboutCloseButton")
                        .padding(.bottom, 8)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.surface)
            .navigationTitle(L("About"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Close")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            async let serverTask: ServerVersionStatus = ServerVersionStatus.fetch()
            async let settingsTask = try? LinksAPI.extensionSettings()
            server = await serverTask
            if let settings = await settingsTask {
                let lang = AppLanguage.current.rawValue
                let text = settings.aboutPitchText?[lang]?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let text, !text.isEmpty {
                    pitchOverride = text
                }
            }
        }
    }

    private func versionRow(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
