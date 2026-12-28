import SwiftUI

/// Compact "About" sheet opened from the user icon menu: long wordmark logo, short pitch,
/// and the current app & server versions.
struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var server: ServerVersionStatus = .checking

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer(minLength: 8)

                Image("BrandWordmark")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 44)
                    .accessibilityLabel("Brief4you")

                Text(L("Turn YouTube videos, articles, PDFs, and feeds into concise AI briefs and ready-to-listen podcasts."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                VStack(spacing: 10) {
                    versionRow(L("App"), AppVersion.label, id: "aboutAppVersion")
                    Divider().overlay(Theme.border)
                    versionRow(L("Server"), server.label, id: "aboutServerVersion")
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))

                Button(L("Close")) { dismiss() }
                    .buttonStyle(.primary)
                    .frame(maxWidth: 160)
                    .accessibilityIdentifier("aboutCloseButton")

                Spacer(minLength: 8)
            }
            .padding(24)
            .background(Theme.surface)
            .navigationTitle(L("About"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Close")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .task {
            server = .checking
            server = await ServerVersionStatus.fetch()
        }
    }

    private func versionRow(_ title: String, _ value: String, id: String) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(id)
        }
    }
}
