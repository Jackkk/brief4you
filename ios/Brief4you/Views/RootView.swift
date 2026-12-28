import SwiftUI

/// Shows the sign-in screen or the app, in the language chosen in the profile.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signedOut:
                SignInView()
            case .signedIn:
                MainView()
            }
        }
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .preferredColorScheme(.light)
        .environment(\.locale, model.language.locale)
        // Rebuild every screen when the language changes, so all texts switch at once.
        .id(model.language)
        .task { await model.start() }
    }
}
