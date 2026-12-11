import SwiftUI

/// "My Links" header with the tabs (Links | Projects | Prompts | Profile), like the web app.
struct MainView: View {
    enum Page: Hashable { case links, projects, prompts, profile }

    @Environment(AppModel.self) private var model

    private var page: Page {
        get { model.page }
        nonmutating set { model.page = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch page {
                    case .links:
                        LibraryView(library: model.library)
                    case .projects:
                        ProjectsView(projects: model.projects, library: model.library)
                    case .prompts:
                        PromptsView(prompts: model.prompts)
                    case .profile:
                        ProfileView()
                    }
                }
                .padding(16)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await refresh() }
        }
        .onChange(of: model.isAdmin) { _, isAdmin in
            if !isAdmin && page == .prompts { page = .links }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("My Links"))
                    .font(.title2.bold())
                Spacer()
                if page != .profile {
                    Button(L("Refresh")) {
                        Task { await refresh() }
                    }
                    .buttonStyle(.web(.secondary, small: true))
                }
            }
            HStack(spacing: 4) {
                tab(L("Links"), .links)
                tab(L("Projects"), .projects)
                if model.isAdmin {
                    tab(L("Prompts"), .prompts)
                }
                tab(L("Profile"), .profile)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Theme.background)
    }

    private func tab(_ title: String, _ target: Page) -> some View {
        Button(title) {
            // Tapping "Projects" again goes back to the list of projects.
            if target == .projects && page == .projects { model.projects.openProjectID = nil }
            page = target
        }
            .buttonStyle(TabButtonStyle(isActive: page == target))
            .accessibilityIdentifier("tab-\(target)")
            .accessibilityAddTraits(page == target ? .isSelected : [])
    }

    private func refresh() async {
        switch page {
        case .links:
            await model.library.load(model)
            await model.projects.load(model)
        case .projects:
            await model.projects.load(model)
            await model.library.load(model)
        case .prompts: await model.prompts.load(model)
        case .profile: await model.refreshProfile()
        }
    }
}

/// White tab, or blue when selected (`.tab` / `.tab.active` on the web).
private struct TabButtonStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(isActive ? .white : Theme.text)
            .background(isActive ? Theme.accent : .white, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isActive ? Theme.accent : Theme.border))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Red text in a light red box, for errors at the top of a page.
struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Text(message)
                .foregroundStyle(Theme.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(Theme.muted)
            }
            .accessibilityLabel(L("Dismiss"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.dangerBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.danger.opacity(0.4)))
    }
}
