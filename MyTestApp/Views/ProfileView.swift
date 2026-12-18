import SwiftUI

/// The "Profile" tab: who is signed in, the language setting, today's usage, Sign out and the app and server versions.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var isSaving = false
    @State private var confirmSignOut = false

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
            .confirmationDialog(L("Sign out of My Test App?"), isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button(L("Sign out"), role: .destructive) {
                    Task { await model.signOut() }
                }
                Button(L("Cancel"), role: .cancel) {}
            }

        VersionCard()
    }

    private func account(_ me: Me) -> some View {
        HStack(spacing: 12) {
            Avatar(me: me)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(me.name.flatMap { $0.isEmpty ? nil : $0 } ?? me.email)
                        .font(.headline)
                    if me.isAdmin {
                        Badge(text: L("Admin"))
                    }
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
