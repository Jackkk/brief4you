import SwiftUI
import UIKit

/// The "Profile" tab: who is signed in, the language setting, today's usage, Sign out and the app and server versions.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var isSaving = false
    @State private var confirmSignOut = false
    @State private var confirmDeleteAccount = false
    @State private var isDeletingAccount = false
    @State private var copiedShortcutURL = false
    @State private var showStorageManager = false
    @State private var localStorageBytes: Int64 = 0

    var body: some View {
        if let error {
            ErrorBanner(message: error) { self.error = nil }
        }

        if let me = model.me {
            account(me)
            languageCard
            usage(me)
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text(L("Loading… (the free server can take up to a minute to wake up)"))
            }
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .task { await model.refreshProfile() }
            languageCard
        }

        Button(L("Sign out")) { confirmSignOut = true }
            .buttonStyle(.danger)
            .confirmationDialog(L("Sign out of Brief4you?"), isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button(L("Sign out"), role: .destructive) {
                    Task { await model.signOut() }
                }
                Button(L("Cancel"), role: .cancel) {}
            }

        Button(isDeletingAccount ? L("Deleting…") : L("Delete account")) {
            confirmDeleteAccount = true
        }
        .buttonStyle(.danger)
        .disabled(isDeletingAccount)
        .confirmationDialog(
            L("Permanently delete your account and private data? This cannot be undone."),
            isPresented: $confirmDeleteAccount,
            titleVisibility: .visible
        ) {
            Button(L("Delete account permanently"), role: .destructive) {
                isDeletingAccount = true
                Task {
                    error = await model.deleteAccount()
                    isDeletingAccount = false
                }
            }
            Button(L("Cancel"), role: .cancel) {}
        }

        storageCard
        quickSaveShortcutCard

        VersionCard()
            .onAppear { localStorageBytes = PodcastFiles.totalSizeBytes() }
            .sheet(isPresented: $showStorageManager, onDismiss: {
                localStorageBytes = PodcastFiles.totalSizeBytes()
            }) {
                PodcastStorageView()
            }
    }

    private var storageCard: some View {
        let isFrench = AppLanguage.current == .french
        return Button {
            showStorageManager = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "internaldrive")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: isFrench ? "Stockage des podcasts" : "Podcast storage")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text(verbatim: isFrench
                         ? "\(PodcastFiles.formattedSize(localStorageBytes)) sur cet iPhone · gérer ou libérer de l’espace"
                         : "\(PodcastFiles.formattedSize(localStorageBytes)) on this iPhone · manage or free up space")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.muted)
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    private var quickSaveShortcutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "hand.tap.fill")
                    .foregroundStyle(Theme.accent)
                Text(L("Quick Save (Back Tap / Action Button)"))
                    .font(.headline)
            }
            Text(L("Skip YouTube’s “More” menu: create an iOS Shortcut with one action — “Open URL” → brief4you://add — then assign it to Back Tap (Settings → Accessibility → Touch) or the Action Button."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            Button {
                UIPasteboard.general.string = "brief4you://add"
                copiedShortcutURL = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    copiedShortcutURL = false
                }
            } label: {
                Label(
                    copiedShortcutURL ? L("Copied brief4you://add") : L("Copy brief4you://add"),
                    systemImage: copiedShortcutURL ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(.web(.secondary, small: true))
        }
        .card()
    }

    private func account(_ me: Me) -> some View {
        HStack(spacing: 12) {
            Avatar(me: me)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(me.name.flatMap { $0.isEmpty ? nil : $0 } ?? me.email)
                        .font(.headline)
                    PlanBadge(me: me)
                }
                Text(me.email)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
        }
        .card()
    }

    private var languageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Language"))
                .font(.headline)
            Text(L("Used for the app, the share sheet and the AI analysis of new videos."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            Picker(L("Language"), selection: Binding(
                get: { model.language },
                set: { newValue in
                    guard newValue != model.language else { return }
                    isSaving = true
                    Task {
                        error = await model.setLanguage(newValue)
                        isSaving = false
                    }
                }
            )) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.nativeName).tag(language)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isSaving)
            .accessibilityIdentifier("languagePicker")
        }
        .card()
    }

    private func usage(_ me: Me) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("New analyses today"))
                .font(.headline)
            if let limit = me.dailyLimit, limit > 0 {
                Text(L("\(me.analysesToday) of \(limit)"))
                ProgressView(value: Double(min(me.analysesToday, limit)), total: Double(limit))
            } else {
                Text(L("\(me.analysesToday) (unlimited)"))
            }
            Text(L("Videos that already have an analysis in your language are free."))
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .card()
    }
}

/// Google profile picture, or the first letter of the name.
private struct Avatar: View {
    let me: Me

    var body: some View {
        AsyncImage(url: me.image.flatMap(URL.init(string:))) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(String((me.name ?? me.email).prefix(1)).uppercased())
                .font(.title3.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.accent)
        }
        .frame(width: 48, height: 48)
        .clipShape(Circle())
    }
}

/// Compact pill showing "OWNER", "ADMIN", or "FREE" aligned with the web app.
struct PlanBadge: View {
    let me: Me

    private var label: String {
        if me.isOwner || me.role == "owner" { return L("Owner") }
        if me.isAdmin || me.role == "admin" { return L("Admin") }
        return L("Free")
    }

    var body: some View {
        Text(label.uppercased())
            .font(.caption2.weight(.bold))
            .tracking(0.5)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(colors.text)
            .background(colors.fill, in: Capsule())
    }

    private var colors: (text: Color, fill: Color) {
        if me.isOwner || me.role == "owner" {
            return (Theme.violet, Theme.violetBackground)
        }
        if me.isAdmin || me.role == "admin" {
            return (Theme.accent, Theme.accentSoft)
        }
        return (Theme.muted, Theme.badgeBackground)
    }
}
