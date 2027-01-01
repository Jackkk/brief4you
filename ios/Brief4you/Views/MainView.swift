import SwiftUI

/// "Brief4you" header with the tabs (Links | Projects | Podcast | Prompts | Profile), like the web app.
struct MainView: View {
    enum Page: Hashable { case links, rss, projects, podcast, prompts, messages, profile }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showAbout = false

    private var page: Page {
        get { model.page }
        nonmutating set { model.page = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.border)
            ScrollView {
                Group {
                    if page == .links || page == .projects {
                        LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                            if page == .links {
                                LibraryView(library: model.library)
                            } else {
                                ProjectsView(projects: model.projects, library: model.library)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            switch page {
                            case .rss:
                                RssStreamView()
                            case .podcast:
                                PodcastView(podcasts: model.podcasts, projects: model.projects, library: model.library)
                            case .prompts:
                                PromptsView(prompts: model.prompts)
                            case .messages:
                                MessagesView()
                            case .profile:
                                ProfileView()
                            case .links, .projects:
                                EmptyView()
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await refresh() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                PlayerBar(player: model.player)
                bottomTabBar
            }
        }
        // A video (YouTube player and chapters) or a PDF, from the library or a project.
        .sheet(item: Binding(
            get: { model.library.viewer },
            set: { model.library.viewer = $0 }
        )) { viewer in
            switch viewer {
            case .video(let link): VideoPlayerScreen(link: link)
            case .pdf(let link): PDFViewerScreen(link: link)
            }
        }
        .sheet(isPresented: $showAbout) {
            AboutSheet()
        }
        .sheet(isPresented: Bindable(model.podcasts).showTopicSheet) {
            TopicPodcastSheet(podcasts: model.podcasts, startWithVoice: model.podcasts.startTopicWithVoice)
        }
        .onChange(of: model.isAdmin) { _, isAdmin in
            if !isAdmin && page == .prompts { page = .links }
        }
        // Live SSE sync + foreground catch-up while active; stop immediately when backgrounded.
        .onAppear {
            if scenePhase == .active {
                model.startLiveSync()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // Start SSE immediately so events aren't missed while foreground catch-up is running.
                model.startLiveSync()
                Task {
                    await model.syncOnForeground(activePage: page)
                }
            case .background, .inactive:
                model.stopLiveSync()
                model.podcasts.stopPolling()
            default:
                break
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image("BrandWordmark")
                .resizable()
                .scaledToFit()
                .frame(height: 28)
                .accessibilityLabel("Brief4you")
            Spacer()
            profileButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Theme.background)
    }

    /// Native thumb-zone bottom navigation bar (DESIGN.md D2: Library · Feeds · Projects · Podcasts).
    private var bottomTabBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.border)
            HStack(spacing: 0) {
                bottomTabItem(L("Library"), systemImage: "books.vertical", activeImage: "books.vertical.fill", target: .links, tint: Theme.accent)
                bottomTabItem(L("Feeds"), systemImage: "dot.radiowaves.up.forward", activeImage: "dot.radiowaves.up.forward", target: .rss, tint: Theme.accent)
                bottomTabItem(L("Projects"), systemImage: "folder", activeImage: "folder.fill", target: .projects, tint: Theme.accent)
                bottomTabItem(L("Podcasts"), systemImage: "headphones", activeImage: "headphones", target: .podcast, tint: Theme.accent)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background(Theme.surface.opacity(0.96))
        }
    }

    private func bottomTabItem(_ title: String, systemImage: String, activeImage: String, target: Page, tint: Color) -> some View {
        let isActive = page == target
        return Button {
            if target == .projects && page == .projects { model.projects.openProjectID = nil }
            if target == .podcast && page == .podcast { model.podcasts.openProjectID = nil }
            page = target
        } label: {
            VStack(spacing: 3) {
                Image(systemName: isActive ? activeImage : systemImage)
                    .font(.system(size: 19, weight: isActive ? .semibold : .regular))
                Text(title)
                    .font(.system(size: 10.5, weight: isActive ? .bold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? tint : Theme.muted)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(target)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func tabs(compact: Bool) -> some View {
        HStack(spacing: 4) { tabButtons(compact: compact) }
            .fixedSize()
    }

    private var profileButton: some View {
        let isActive = page == .profile || page == .messages || page == .prompts
        let unread = model.rss.unreadCount
        return Menu {
            Button {
                page = .messages
            } label: {
                Label(
                    unread > 0 ? L("Messages (\(unread))") : L("Messages"),
                    systemImage: unread > 0 ? "envelope.badge" : "envelope"
                )
            }
            Button {
                page = .profile
            } label: {
                Label(L("Profile"), systemImage: "person.crop.circle")
            }
            if model.isAdmin {
                Button {
                    page = .prompts
                } label: {
                    Label(L("Prompts"), systemImage: "slider.horizontal.3")
                }
            }
            Divider()
            Button {
                showAbout = true
            } label: {
                Label(L("About"), systemImage: "info.circle")
            }
            .accessibilityIdentifier("menuAboutButton")
            Button(role: .destructive) {
                Task { await model.signOut() }
            } label: {
                Label(L("Sign out"), systemImage: "rectangle.portrait.and.arrow.right")
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let me = model.me, let url = me.image.flatMap(URL.init(string:)) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            userInitialOrIcon
                        }
                    } else {
                        userInitialOrIcon
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(Circle())
                .overlay(
                    Circle().stroke(isActive ? Theme.accent : Theme.border, lineWidth: isActive ? 2 : 1)
                )

                if unread > 0 {
                    Text(unread > 99 ? "99+" : "\(unread)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Color(hex: 0xE11D48), in: Capsule())
                        .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                        .offset(x: 5, y: -4)
                }
            }
        }
        .accessibilityLabel(L("Profile"))
        .accessibilityIdentifier("tab-profile")
    }

    @ViewBuilder
    private var userInitialOrIcon: some View {
        if let me = model.me {
            Text(String((me.name ?? me.email).prefix(1)).uppercased())
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.accent)
        } else {
            Image(systemName: "person.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white)
        }
    }

    @ViewBuilder
    private func tabButtons(compact: Bool) -> some View {
        tab(L("Library"), .links, compact: compact)
        tab(L("Feeds"), .rss, compact: compact)
        tab(L("Projects"), .projects, compact: compact)
        tab(L("Podcasts"), .podcast, compact: compact)
        if model.isAdmin {
            tab(L("Prompts"), .prompts, compact: compact)
        }
    }

    private func tab(_ title: String, _ target: Page, compact: Bool) -> some View {
        Button(title) {
            // Tapping "Projects" or "Podcast" again goes back to its list of projects.
            if target == .projects && page == .projects { model.projects.openProjectID = nil }
            if target == .podcast && page == .podcast { model.podcasts.openProjectID = nil }
            page = target
        }
            .buttonStyle(TabButtonStyle(isActive: page == target, compact: compact))
            .accessibilityIdentifier("tab-\(target)")
            .accessibilityAddTraits(page == target ? .isSelected : [])
    }

    private func refresh() async {
        switch page {
        case .links:
            await model.library.load(model)
            await model.projects.load(model)
            await model.rss.load(model)
        case .rss:
            await model.rss.load(model)
        case .projects:
            await model.projects.load(model)
            await model.library.load(model)
            await model.rss.load(model)
        case .podcast:
            await model.podcasts.load(model)
            await model.projects.load(model)
            await model.library.load(model)
            await model.rss.load(model)
        case .prompts: await model.prompts.load(model)
        case .messages: await model.rss.refreshMessages()
        case .profile: await model.refreshProfile()
        }
    }
}

/// White tab, or blue when selected (`.tab` / `.tab.active` on the web).
private struct TabButtonStyle: ButtonStyle {
    let isActive: Bool
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline : .body)
            .lineLimit(1)
            .padding(.horizontal, compact ? 10 : 14)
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
