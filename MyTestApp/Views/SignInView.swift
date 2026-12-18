import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: "Brief4you")
                    .font(.title.bold())

                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Save YouTube videos and get an AI summary, the main insights and the conclusion of each one."))
                    Text(L("Sign in with your Google account to see your library. New here? Signing in creates your account."))
                        .foregroundStyle(Theme.muted)
                        .font(.subheadline)

                    Button {
                        Task { await model.signIn(using: webAuthenticationSession) }
                    } label: {
                        HStack(spacing: 8) {
                            if model.isSigningIn {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                            }
                            Text(L("Sign in with Google"))
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primary)
                    .disabled(model.isSigningIn)
                    .accessibilityIdentifier("signInButton")

                    if let message = model.signInMessage {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Theme.danger)
                    }
                }
                .card()

                VersionFooter()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
