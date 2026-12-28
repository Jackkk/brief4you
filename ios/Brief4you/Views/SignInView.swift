import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image("BrandMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 30, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        Text(verbatim: "Brief4you")
                            .font(.title2.bold())
                            .foregroundStyle(Theme.text)
                    }

                    Text(L("Understand more. Your way."))
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.text)
                        .padding(.top, 8)

                    HStack(spacing: 6) {
                        Text(L("VIDEOS"))
                            .foregroundStyle(Theme.muted)
                        Text("·")
                            .foregroundStyle(Theme.border)
                        Text(L("DOCUMENTS"))
                            .foregroundStyle(Theme.muted)
                        Text("·")
                            .foregroundStyle(Theme.border)
                        Text(L("PODCASTS"))
                            .foregroundStyle(Theme.violet)
                    }
                    .font(.caption.weight(.bold))
                    .tracking(1.1)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)

                VStack(alignment: .leading, spacing: 14) {
                    Text(L("Save YouTube videos, web articles, and PDFs. Get clear AI summaries, key insights, and private podcasts you can listen to anywhere."))
                        .font(.body)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)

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
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.primary)
                    .disabled(model.isSigningIn)
                    .accessibilityIdentifier("signInButton")

                    Text(L("Google sign-in only — no password required."))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .center)

                    if let message = model.signInMessage {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Theme.danger)
                    }
                }
                .card(padding: 20)

                VersionFooter()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 28)
        }
        .background(Theme.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
