import SwiftUI
import UIKit

// MARK: - "From my RSS" Tab

struct RssStreamView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var selectedFeedID: Int?
    @State private var activePost: RssPostHeader?

    private var filteredPosts: [RssPostHeader] {
        var list = model.rss.posts
        if let fid = selectedFeedID {
            list = list.filter { $0.feedID == fid }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(q) ||
                $0.feedTitle.lowercased().contains(q) ||
                ($0.summaryExcerpt?.lowercased().contains(q) ?? false)
            }
        }
        return list
    }

    var body: some View {
        if let err = model.rss.error {
            ErrorBanner(message: err) { model.rss.error = nil }
        }

        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField(L("Search in my RSS…"), text: $query)
                    .webField()

                Button {
                    Task { await model.rss.pollAll(model) }
                } label: {
                    if model.rss.isPolling {
                        ProgressView()
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(.white, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.rss.isPolling || model.rss.feeds.isEmpty)
                .accessibilityLabel(L("Check feeds now"))
            }

            if model.rss.feeds.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(title: L("All origins"), id: nil)
                        ForEach(model.rss.feeds) { feed in
                            filterChip(title: feed.title, id: feed.id)
                        }
                    }
                }
            }
        }

        if model.rss.feeds.isEmpty && !model.rss.isLoading {
            VStack(spacing: 12) {
                Image(systemName: "dot.radiowaves.up.forward")
                    .font(.largeTitle)
                    .foregroundStyle(Theme.violet)
                Text(L("No RSS feeds subscribed yet"))
                    .font(.headline)
                Text(L("Subscribe to blogs, news sites, or YouTube channels from the Links tab or inside a Project."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button(L("Go to Links")) { model.page = .links }
                    .buttonStyle(.primary)
            }
            .padding(.vertical, 12)
            .card()
        } else if filteredPosts.isEmpty {
            if model.rss.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading RSS posts…"))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            } else {
                Text(L("No new posts yet. Only articles and videos published after you subscribed appear here."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .card()
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(filteredPosts) { post in
                    Button {
                        activePost = post
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(post.feedTitle)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .foregroundStyle(post.feedKind == "youtube" ? Color(hex: 0xBE123C) : Theme.violet)
                                    .background(
                                        post.feedKind == "youtube" ? Color(hex: 0xFFF1F2) : Theme.violetBackground,
                                        in: Capsule()
                                    )
                                if let date = post.publishedAt {
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                if post.analysisStatus == "done" {
                                    Image(systemName: "sparkles")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Theme.violet)
                                }
                            }
                            Text(post.title)
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                                .multilineTextAlignment(.leading)
                            if let excerpt = post.summaryExcerpt, !excerpt.isEmpty {
                                Text(excerpt)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
                        .shadow(color: Color.black.opacity(0.04), radius: 5, x: 0, y: 2)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        Color.clear.frame(height: 0)
            .task {
                await model.rss.load(model)
            }
            .sheet(item: $activePost) { post in
                PostReaderSheet(postID: post.id, fallbackHeader: post) {
                    Task { await model.rss.load(model) }
                }
            }
    }

    private func filterChip(title: String, id: Int?) -> some View {
        let active = selectedFeedID == id
        return Button(title) {
            selectedFeedID = id
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(active ? .white : Theme.text)
        .background(active ? Theme.accent : .white, in: Capsule())
        .overlay(Capsule().stroke(active ? Theme.accent : Theme.border))
    }
}

// MARK: - RSS Post Reader Overlay

struct PostReaderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let postID: Int
    var fallbackHeader: RssPostHeader?
    var onUpdated: (() -> Void)?

    @State private var detail: RssPostDetail?
    @State private var isLoading = true
    @State private var isSummarizing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Text(detail?.feedTitle ?? fallbackHeader?.feedTitle ?? "RSS")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .foregroundStyle(Theme.violet)
                            .background(Theme.violetBackground, in: Capsule())
                        if let dt = detail?.publishedAt ?? fallbackHeader?.publishedAt {
                            Text(dt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if let urlStr = detail?.url ?? fallbackHeader?.url, let u = URL(string: urlStr) {
                            Button {
                                openURL(u)
                            } label: {
                                Label(L("Original"), systemImage: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.web(.secondary, small: true))
                        }
                    }

                    Text(detail?.title ?? fallbackHeader?.title ?? "")
                        .font(.title3.bold())
                        .foregroundStyle(Theme.text)

                    if let err = error {
                        ErrorBanner(message: err) { error = nil }
                    }

                    // AI Summary Card (on-demand or already generated)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(L("AI Summary"), systemImage: "sparkles")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.violet)
                            Spacer()
                            if detail?.analysis == nil {
                                Button {
                                    Task { await summarize() }
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSummarizing { ProgressView().scaleEffect(0.75) }
                                        Text(isSummarizing ? L("Summarizing…") : L("Generate AI summary"))
                                    }
                                }
                                .buttonStyle(.web(.primary, small: true))
                                .disabled(isSummarizing || isLoading)
                            }
                        }

                        if let sections = detail?.analysis?.sections, !sections.isEmpty {
                            ForEach(Array(sections.enumerated()), id: \.offset) { index, sec in
                                if index > 0 { Divider().overlay(Theme.border) }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(sec.title)
                                        .font(.subheadline.weight(.bold))
                                    MarkdownText(sec.content)
                                }
                            }
                        } else if let aErr = detail?.analysisError, !aErr.isEmpty {
                            Text(aErr)
                                .font(.caption)
                                .foregroundStyle(Theme.danger)
                        } else {
                            Text(L("On-demand mode: tap above to summarize this post with Gemini."))
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(14)
                    .background(Theme.violetBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.violet.opacity(0.25)))

                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(L("Loading content…"))
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    } else if let bodyText = detail?.contentText, !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(
                                Array(bodyText.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.enumerated()),
                                id: \.offset
                            ) { _, para in
                                Text(para.trimmingCharacters(in: .whitespacesAndNewlines))
                                    .font(.body)
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        .card()
                    } else {
                        Text(L("No full text was included in the feed for this item. Tap Original above to open it."))
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                            .card()
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(L("RSS Post"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Close")) { dismiss() }
                }
            }
        }
        .task { await loadDetail() }
    }

    private func loadDetail() async {
        isLoading = true
        defer { isLoading = false }
        do {
            detail = try await LinksAPI.rssPost(id: postID)
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func summarize() async {
        isSummarizing = true
        error = nil
        defer { isSummarizing = false }
        do {
            detail = try await LinksAPI.summarizeRssPost(id: postID)
            onUpdated?()
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }
}

// MARK: - RSS Feeds CRUD Section (Catalog & Project Detail)

struct RssFeedSectionView: View {
    @Environment(AppModel.self) private var model
    var projectID: String?
    var showQuickAdd = false

    @State private var quickURL = ""
    @State private var isAdding = false
    @State private var infoFeed: RssFeed?
    @State private var openFeed: RssFeed?
    @State private var editingFeed: RssFeed?
    @State private var deletingFeed: RssFeed?
    @State private var pollingFeedID: Int?
    @State private var localError: String?

    private var feeds: [RssFeed] {
        if let projectID {
            return model.rss.feeds(inProject: projectID)
        }
        return model.rss.feeds
    }

    var body: some View {
        if showQuickAdd || !feeds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "dot.radiowaves.up.forward")
                        .foregroundStyle(Theme.violet)
                    Text(L("RSS Feeds & Channels (\(feeds.count))"))
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                }

                if let localError {
                    ErrorBanner(message: localError) { self.localError = nil }
                }

                if showQuickAdd {
                    HStack(spacing: 8) {
                        TextField(L("Website, RSS URL, or YouTube @channel…"), text: $quickURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .webField()
                        Button {
                            Task { await addQuickFeed() }
                        } label: {
                            if isAdding {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "plus")
                                    .font(.subheadline.weight(.bold))
                            }
                        }
                        .buttonStyle(.web(.primary, small: true))
                        .disabled(isAdding || quickURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                ForEach(feeds) { feed in
                    feedCard(feed)
                }
            }
            .padding(.top, 4)
            .sheet(item: $infoFeed) { feed in
                FeedInfoSheet(feed: feed)
            }
            .sheet(item: $openFeed) { feed in
                FeedPostsSheet(feed: feed)
            }
            .sheet(item: $editingFeed) { feed in
                EditRssFeedSheet(feed: feed)
            }
            .confirmationDialog(
                L("Delete RSS feed?"),
                isPresented: Binding(get: { deletingFeed != nil }, set: { if !$0 { deletingFeed = nil } }),
                titleVisibility: .visible
            ) {
                if let feed = deletingFeed {
                    Button(L("Delete"), role: .destructive) {
                        Task { await deleteFeed(feed) }
                    }
                }
                Button(L("Cancel"), role: .cancel) {}
            }
        }
    }

    private func feedCard(_ feed: RssFeed) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: feed.kind == "youtube" ? "play.rectangle.fill" : "dot.radiowaves.up.forward")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(feed.kind == "youtube" ? Color(hex: 0xE11D48) : Theme.violet)
                    .frame(width: 34, height: 34)
                    .background(
                        feed.kind == "youtube" ? Color(hex: 0xFFF1F2) : Theme.violetBackground,
                        in: RoundedRectangle(cornerRadius: 8)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        openFeed = feed
                    } label: {
                        Text(feed.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 6) {
                        Badge(text: L("\(feed.postCount) posts"))
                        if !feed.enabled {
                            Badge(text: L("Paused"), kind: .attention)
                        }
                        if feed.priorityWeight >= 3 {
                            Badge(text: L("High priority"))
                        } else if feed.priorityWeight <= 1 {
                            Badge(text: L("Low priority"))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 6) {
                if projectID == nil {
                    FlowLayout(spacing: 4) {
                        ForEach(feed.projectIDs, id: \.self) { pid in
                            if let name = model.projects.name(of: pid) {
                                ProjectTag(name: name)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer()
                }

                // `i` Info icon button (7-day stats & main website URL)
                iconButton("info.circle", fg: Theme.accent, bg: Theme.accentSoft, label: L("Feed info")) {
                    infoFeed = feed
                }

                // Refresh / poll icon button
                Button {
                    Task { await pollOne(feed) }
                } label: {
                    Group {
                        if pollingFeedID == feed.id {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                }
                .buttonStyle(.plain)
                .disabled(pollingFeedID == feed.id)

                // Edit icon button
                iconButton("pencil", fg: Theme.muted, bg: Theme.background, label: L("Edit")) {
                    editingFeed = feed
                }

                // Detach (if inside a project) or Delete
                if let projectID {
                    iconButton("folder.badge.minus", fg: Theme.muted, bg: Theme.background, label: L("Remove from project")) {
                        Task { await detach(feed, from: projectID) }
                    }
                }

                iconButton("trash", fg: Theme.danger, bg: Theme.dangerBackground.opacity(0.6), label: L("Delete")) {
                    deletingFeed = feed
                }
            }
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
        .shadow(color: Color.black.opacity(0.03), radius: 5, x: 0, y: 2)
    }

    private func iconButton(_ symbol: String, fg: Color, bg: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(fg)
                .frame(width: 32, height: 32)
                .background(bg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func addQuickFeed() async {
        let trimmed = quickURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isAdding = true
        localError = nil
        defer { isAdding = false }
        do {
            _ = try await LinksAPI.createRssFeed(url: trimmed, projectIDs: projectID.map { [$0] } ?? [])
            quickURL = ""
            await model.rss.load(model)
        } catch {
            localError = LinksAPI.message(for: error)
        }
    }

    private func pollOne(_ feed: RssFeed) async {
        pollingFeedID = feed.id
        defer { pollingFeedID = nil }
        do {
            _ = try await LinksAPI.pollRssFeed(id: feed.id)
            await model.rss.load(model)
        } catch {
            localError = LinksAPI.message(for: error)
        }
    }

    private func detach(_ feed: RssFeed, from pid: String) async {
        do {
            _ = try await LinksAPI.updateRssFeed(id: feed.id, projectIDs: feed.projectIDs.filter { $0 != pid })
            await model.rss.load(model)
        } catch {
            localError = LinksAPI.message(for: error)
        }
    }

    private func deleteFeed(_ feed: RssFeed) async {
        do {
            try await LinksAPI.deleteRssFeed(id: feed.id)
            await model.rss.load(model)
        } catch {
            localError = LinksAPI.message(for: error)
        }
    }
}

// MARK: - `i` Feed Info Sheet (7-day activity chart & main website URL)

struct FeedInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let feed: RssFeed
    @State private var copied = false

    private var maxDayCount: Int {
        max(feed.dailyCounts.map(\.count).max() ?? 1, 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(feed.title)
                            .font(.title3.bold())
                        Text(feed.kind == "youtube" ? L("YouTube Channel RSS Feed") : L("RSS / Atom Feed"))
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }

                    if let site = feed.siteURL, let siteURL = URL(string: site) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Main website"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                            Link(destination: siteURL) {
                                HStack(spacing: 4) {
                                    Text(site)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Image(systemName: "arrow.up.right.square")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                            }
                        }
                        .card()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Feed XML URL"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                        Text(feed.feedURL)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = feed.feedURL
                            copied = true
                        } label: {
                            Label(copied ? L("Copied") : L("Copy feed URL"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.web(.secondary, small: true))
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(L("Activity (last 7 days)"))
                                .font(.headline)
                            Spacer()
                            Badge(text: L("\(feed.weekTotal) items / 7d"))
                        }

                        HStack(alignment: .bottom, spacing: 8) {
                            ForEach(feed.dailyCounts) { day in
                                VStack(spacing: 4) {
                                    Text("\(day.count)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(Theme.text)
                                    GeometryReader { geo in
                                        let ratio = day.count > 0 ? max(0.14, CGFloat(day.count) / CGFloat(maxDayCount)) : 0.05
                                        VStack {
                                            Spacer(minLength: 0)
                                            RoundedRectangle(cornerRadius: 5)
                                                .fill(day.count > 0 ? Theme.violet : Theme.border)
                                                .frame(height: geo.size.height * ratio)
                                        }
                                    }
                                    .frame(height: 80)
                                    Text(String(day.date.suffix(5)))
                                        .font(.caption2)
                                        .foregroundStyle(Theme.muted)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }

                        Text(L("Collected posts stored in Brief4you: \(feed.postCount)"))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    .card()
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(L("Feed Info"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Close")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Feed Posts Sheet (when tapping an RSS feed in Catalog or Project)

struct FeedPostsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let feed: RssFeed

    @State private var posts: [RssPostHeader] = []
    @State private var isLoading = true
    @State private var isPolling = false
    @State private var activePost: RssPostHeader?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error {
                        ErrorBanner(message: error) { self.error = nil }
                    }
                    HStack {
                        if let site = feed.siteURL, let u = URL(string: site) {
                            Link(destination: u) {
                                Label(L("Open website"), systemImage: "safari")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        Spacer()
                        Button {
                            Task { await checkNow() }
                        } label: {
                            HStack(spacing: 4) {
                                if isPolling { ProgressView().scaleEffect(0.75) }
                                Text(isPolling ? L("Checking…") : L("Check for new posts"))
                            }
                        }
                        .buttonStyle(.web(.secondary, small: true))
                        .disabled(isPolling)
                    }

                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(L("Loading posts…"))
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    } else if posts.isEmpty {
                        Text(L("No new posts collected since you subscribed. Only new posts published from now on will appear here."))
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                            .card()
                    } else {
                        ForEach(posts) { post in
                            Button {
                                activePost = post
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    if let dt = post.publishedAt {
                                        Text(dt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption)
                                            .foregroundStyle(Theme.muted)
                                    }
                                    Text(post.title)
                                        .font(.headline)
                                        .foregroundStyle(Theme.text)
                                        .multilineTextAlignment(.leading)
                                    if let excerpt = post.summaryExcerpt, !excerpt.isEmpty {
                                        Text(excerpt)
                                            .font(.subheadline)
                                            .foregroundStyle(Theme.muted)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .card()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(feed.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Close")) { dismiss() }
                }
            }
        }
        .task { await loadPosts() }
        .sheet(item: $activePost) { post in
            PostReaderSheet(postID: post.id, fallbackHeader: post) {
                Task { await loadPosts() }
            }
        }
    }

    private func loadPosts() async {
        isLoading = true
        defer { isLoading = false }
        do {
            posts = try await LinksAPI.rssPosts(feedID: feed.id)
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func checkNow() async {
        isPolling = true
        defer { isPolling = false }
        do {
            _ = try await LinksAPI.pollRssFeed(id: feed.id)
            await loadPosts()
            await model.rss.load(model)
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }
}

// MARK: - Edit RSS Feed Sheet

struct EditRssFeedSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let feed: RssFeed

    @State private var title: String
    @State private var priority: Int
    @State private var enabled: Bool
    @State private var selection: Set<String>
    @State private var newProjectName = ""
    @State private var isSaving = false
    @State private var error: String?

    init(feed: RssFeed) {
        self.feed = feed
        _title = State(initialValue: feed.title)
        _priority = State(initialValue: feed.priorityWeight)
        _enabled = State(initialValue: feed.enabled)
        _selection = State(initialValue: Set(feed.projectIDs))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error {
                        ErrorBanner(message: error) { self.error = nil }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Title")).font(.subheadline.weight(.semibold))
                        TextField(L("Feed title"), text: $title).webField()
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Priority for scheduled podcasts")).font(.subheadline.weight(.semibold))
                        Picker(L("Priority"), selection: $priority) {
                            Text(L("Low")).tag(1)
                            Text(L("Normal")).tag(2)
                            Text(L("High")).tag(3)
                        }
                        .pickerStyle(.segmented)

                        Toggle(L("Collect new posts automatically"), isOn: $enabled)
                            .padding(.top, 4)
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Connected projects")).font(.subheadline.weight(.semibold))
                        if !model.projects.choices.isEmpty {
                            ProjectChecklist(projects: model.projects.choices, selection: $selection, isDisabled: isSaving)
                        }
                        NewProjectField(name: $newProjectName, isBusy: isSaving) { name in
                            if let created = await model.projects.create(name: name, model) {
                                selection.insert(created.id)
                                newProjectName = ""
                            }
                        }
                    }
                    .card()
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(L("Edit Feed"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) {
                        Task { await save() }
                    }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await LinksAPI.updateRssFeed(
                id: feed.id,
                title: title.trimmingCharacters(in: .whitespaces),
                enabled: enabled,
                priorityWeight: priority,
                projectIDs: Array(selection)
            )
            await model.rss.load(model)
            dismiss()
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }
}

// MARK: - User Inbox Messages Screen

struct MessagesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Messages"))
                    .font(.title3.bold())
                Text(L("RSS volume alerts & scheduled podcast notifications"))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            if model.rss.unreadCount > 0 {
                Button(L("Mark all read")) {
                    Task {
                        try? await LinksAPI.markAllMessagesRead()
                        await model.rss.refreshMessages()
                    }
                }
                .buttonStyle(.web(.secondary, small: true))
            }
        }

        if model.rss.messages.isEmpty {
            Text(L("No messages right now."))
                .foregroundStyle(Theme.muted)
                .card()
        } else {
            ForEach(model.rss.messages) { msg in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        if !msg.isRead {
                            Circle()
                                .fill(Color(hex: 0xE11D48))
                                .frame(width: 9, height: 9)
                                .padding(.top, 5)
                        }
                        Text(msg.title)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        Spacer()
                        if let dt = msg.createdAt {
                            Text(dt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                    }

                    Text(msg.body)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)

                    FlowLayout(spacing: 8) {
                        if msg.actionTarget == "podcast_schedule" {
                            Button(L("Configure RSS priorities & AI prompt →")) {
                                Task {
                                    if !msg.isRead {
                                        try? await LinksAPI.markMessageRead(id: msg.id)
                                        await model.rss.refreshMessages()
                                    }
                                    model.rss.openScheduleRequested = true
                                    model.page = .podcast
                                }
                            }
                            .buttonStyle(.web(.primary, small: true))
                        }

                        if !msg.isRead {
                            Button(L("Mark as read")) {
                                Task {
                                    try? await LinksAPI.markMessageRead(id: msg.id)
                                    await model.rss.refreshMessages()
                                }
                            }
                            .buttonStyle(.web(.secondary, small: true))
                        }

                        Button(L("Delete")) {
                            Task {
                                try? await LinksAPI.deleteMessage(id: msg.id)
                                await model.rss.refreshMessages()
                            }
                        }
                        .buttonStyle(.web(.danger, small: true))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(msg.isRead ? .white : Color(hex: 0xFFF5F7), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(msg.isRead ? Theme.border : Color(hex: 0xE11D48).opacity(0.35)))
            }
        }

        Color.clear.frame(height: 0)
            .task { await model.rss.refreshMessages() }
    }
}

// MARK: - Podcast Schedule Configuration Card (in Podcast tab)

private enum ScheduleSourceMode: String, CaseIterable, Identifiable {
    case allFeeds
    case selectedFeeds
    case byProject

    var id: String { rawValue }
}

struct PodcastScheduleCardView: View {
    @Environment(AppModel.self) private var model
    let projects: [Project]
    let onPodcastTriggered: () async -> Void

    @State private var schedules: [PodcastScheduleConfig] = []
    @State private var isLoading = true
    @State private var editingID: Int? = nil
    @State private var isCreatingNew = false
    @State private var draft: PodcastScheduleConfig?
    @State private var sourceMode: ScheduleSourceMode = .selectedFeeds
    @State private var showAdvanced = false
    @State private var pendingDelete: PodcastScheduleConfig?
    @State private var newTimeDate = Calendar.current.date(from: DateComponents(hour: 18, minute: 30)) ?? .now
    @State private var isSaving = false
    @State private var isDeleting = false
    @State private var runningID: Int?
    @State private var updatingFeedID: Int?
    @State private var feedback: String?
    @State private var feedbackScheduleID: Int?
    @State private var error: String?

    private let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private var isEditing: Bool { isCreatingNew || editingID != nil }
    private var planAllowed: Bool { schedules.first?.planAllowed ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isLoading && schedules.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L("Loading schedules…"))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            } else {
                if !schedules.isEmpty {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Automated schedules (\(schedules.count))"))
                                .font(.headline)
                                .foregroundStyle(Theme.text)
                            Text(L("Each schedule has its own times, RSS feeds, and format."))
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if !isEditing {
                            Button {
                                startCreating()
                            } label: {
                                Label(L("New"), systemImage: "plus")
                            }
                            .buttonStyle(.web(.primary, small: true))
                            .disabled(!planAllowed)
                        }
                    }
                }

                if schedules.isEmpty && !isEditing {
                    emptyView
                        .card()
                }

                if isEditing, draft != nil {
                    editorView
                        .card()
                }

                ForEach(schedules.filter { $0.id != editingID }, id: \.id) { cfg in
                    summaryView(cfg: cfg)
                        .card()
                }
            }
        }
        .task {
            await loadSchedules()
            if model.rss.openScheduleRequested {
                openEditorIfNeeded()
                model.rss.openScheduleRequested = false
            }
        }
        .onChange(of: model.rss.openScheduleRequested) { _, requested in
            if requested {
                openEditorIfNeeded()
                model.rss.openScheduleRequested = false
            }
        }
        .confirmationDialog(
            L("Delete “\(pendingDelete?.name.isEmpty == false ? pendingDelete!.name : "Automated podcast")”?"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("Delete"), role: .destructive) {
                if let target = pendingDelete {
                    Task { await deleteSchedule(target) }
                }
            }
            Button(L("Cancel"), role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            Text(L("Automatic generation for this schedule will stop. Your existing episodes and RSS feeds will not be deleted."))
        }
    }

    // MARK: Empty state

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 42, height: 42)
                .background(Theme.accentSoft, in: Circle())

            Text(L("Automated podcasts"))
                .font(.headline)
                .foregroundStyle(Theme.text)

            Text(L("Create one or more schedules (e.g. AI YouTube in the evening, News every morning), each with its own RSS feeds and times."))
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)

            if !planAllowed {
                Text(L("Automated podcast schedules are not enabled for your current plan."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            } else {
                Button {
                    startCreating()
                } label: {
                    Label(L("Create a schedule"), systemImage: "plus")
                }
                .buttonStyle(.web(.primary, small: true))
                .padding(.top, 2)
            }

            if let feedback, feedbackScheduleID == nil {
                Text(feedback)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    // MARK: Summary view (per schedule)

    private func summaryView(cfg: PodcastScheduleConfig) -> some View {
        let mode = inferSourceMode(cfg)
        let selectedFeeds = model.rss.feeds.filter { cfg.feedIDs.contains($0.id) }
        let selectedProjects = projects.filter { Int($0.id).map(cfg.projectIDs.contains) == true }
        let displayName = cfg.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L("Automated podcast")
            : cfg.name
        let isRunning = cfg.id != nil && runningID == cfg.id

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(displayName)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Badge(text: cfg.enabled ? L("Active") : L("Paused"), kind: cfg.enabled ? .success : .neutral)
                    }
                    Text(cfg.enabled ? L("Running automatically in your timezone.") : L("Saved and currently paused."))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Toggle(L("Active"), isOn: Binding(
                    get: { cfg.enabled },
                    set: { next in Task { await toggleEnabledOptimistic(cfg, next: next) } }
                ))
                .labelsHidden()
                .tint(Theme.accent)
                .disabled(!cfg.planAllowed)
            }

            Divider().overlay(Theme.border)

            VStack(alignment: .leading, spacing: 12) {
                summaryRow(label: L("Cadence")) {
                    FlowLayout(spacing: 6) {
                        ForEach(cfg.times, id: \.self) { slot in
                            Text(slot)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .foregroundStyle(Theme.accent)
                                .background(Theme.accentSoft, in: Capsule())
                        }
                    }
                    Text("\(cfg.dayMode == "per_day" ? L("Custom per day") : formatDays(cfg.activeDays)) · \(cfg.timezone)")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }

                summaryRow(label: L("Sources")) {
                    switch mode {
                    case .selectedFeeds:
                        Text(selectedFeeds.isEmpty
                             ? L("Selected feeds unavailable")
                             : L("\(selectedFeeds.count) selected RSS feed(s)"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        if !selectedFeeds.isEmpty {
                            Text(selectedFeeds.prefix(4).map(\.title).joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(2)
                        }
                    case .byProject:
                        Text(cfg.groupingMode == "per_project" ? L("One episode per project") : L("Selected projects"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        Text(selectedProjects.isEmpty
                             ? L("All projects with RSS feeds")
                             : selectedProjects.map(\.name).joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    case .allFeeds:
                        Text(L("All enabled RSS feeds"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        let activeCount = model.rss.feeds.filter(\.enabled).count
                        Text(L("\(activeCount) feeds included"))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }

                summaryRow(label: L("Format")) {
                    let langLabel = Podcast.SpokenLanguage.from(cfg.language ?? model.language.rawValue).displayLabel
                    let voices = cfg.style == "two_hosts" ? L("Two hosts") : L("Single narrator")
                    let engine = cfg.provider == "fish" ? "Fish Audio" : "Google Gemini TTS"
                    Text("\(cfg.durationMinutes) min · \(voices)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text("\(langLabel) · \(engine)")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }

                summaryRow(label: L("Last run")) {
                    if let lastRun = cfg.lastRunAt {
                        Text(lastRun.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                    } else {
                        Text(L("Not yet run"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                    }
                    Text(L("Max \(cfg.maxPostsPerEpisode) stories · ≥ \(cfg.minPostWords) words"))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }

            Divider().overlay(Theme.border)

            if let error, feedbackScheduleID == cfg.id {
                Text(error).font(.caption).foregroundStyle(Theme.danger)
            }
            if let feedback, feedbackScheduleID == cfg.id {
                Text(feedback)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.success)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await runNow(cfg) }
                } label: {
                    HStack(spacing: 5) {
                        if isRunning { ProgressView().tint(.white).controlSize(.mini) }
                        else { Image(systemName: "play.fill").font(.caption2) }
                        Text(L("Run now"))
                    }
                }
                .buttonStyle(.web(.primary, small: true))
                .disabled(isRunning || !cfg.planAllowed)

                Button {
                    startEditing(cfg)
                } label: {
                    Label(L("Edit"), systemImage: "pencil")
                }
                .buttonStyle(.web(.secondary, small: true))

                Spacer()

                Button {
                    pendingDelete = cfg
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline)
                        .foregroundStyle(Theme.danger)
                        .padding(8)
                }
                .buttonStyle(.plain)
                .disabled(isDeleting)
                .accessibilityLabel(L("Delete schedule"))
            }
        }
    }

    private func summaryRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Editor view (Name + 3 calm sections + collapsible advanced)

    private var editorView: some View {
        guard let cfg = draft else { return AnyView(EmptyView()) }
        return AnyView(
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isCreatingNew ? L("New schedule") : L("Edit schedule"))
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        Text(L("Name it, set delivery times, select its RSS feeds, and pick the audio format."))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button(L("Cancel")) {
                        cancelEditing()
                    }
                    .buttonStyle(.web(.secondary, small: true))
                }

                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Schedule name")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    TextField(L("e.g. AI YouTube, Morning News…"), text: Binding(
                        get: { cfg.name },
                        set: { draft?.name = $0 }
                    ))
                    .webField()
                }

                // Section 1: Cadence
                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Cadence")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Delivery times")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        FlowLayout(spacing: 6) {
                            ForEach(cfg.times, id: \.self) { slot in
                                HStack(spacing: 5) {
                                    Text(slot).font(.caption.weight(.semibold).monospacedDigit())
                                    if cfg.times.count > 1 {
                                        Button {
                                            draft?.times.removeAll { $0 == slot }
                                        } label: {
                                            Image(systemName: "xmark").font(.caption2.weight(.bold))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(L("Remove time"))
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .foregroundStyle(Theme.accent)
                                .background(Theme.accentSoft, in: Capsule())
                            }
                        }
                        HStack(spacing: 8) {
                            DatePicker("", selection: $newTimeDate, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                            Button {
                                let comps = Calendar.current.dateComponents([.hour, .minute], from: newTimeDate)
                                let slot = String(format: "%02d:%02d", comps.hour ?? 7, comps.minute ?? 30)
                                if !(draft?.times.contains(slot) ?? true), (draft?.times.count ?? 0) < 4 {
                                    draft?.times.append(slot)
                                    draft?.times.sort()
                                }
                            } label: {
                                Label(L("Add"), systemImage: "plus")
                            }
                            .buttonStyle(.web(.secondary, small: true))
                            .disabled(cfg.times.count >= 4)
                        }
                    }

                    if sourceMode != .byProject || cfg.dayMode == "same_every_day" {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Active days")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            FlowLayout(spacing: 6) {
                                ForEach(0..<7, id: \.self) { idx in
                                    let on = cfg.activeDays.contains(idx)
                                    Button(L(String.LocalizationValue(dayNames[idx]))) {
                                        if on { draft?.activeDays.removeAll { $0 == idx } }
                                        else { draft?.activeDays.append(idx); draft?.activeDays.sort() }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(on ? Theme.accent : Theme.muted)
                                    .background(on ? Theme.accentSoft : Theme.background, in: Capsule())
                                    .overlay(Capsule().stroke(on ? Theme.accent.opacity(0.35) : Theme.border, lineWidth: 1))
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Timezone")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        HStack(spacing: 6) {
                            TextField("Europe/Paris", text: Binding(
                                get: { cfg.timezone },
                                set: { draft?.timezone = $0 }
                            ))
                            .webField()
                            Button(L("Detect")) {
                                draft?.timezone = TimeZone.current.identifier
                            }
                            .buttonStyle(.web(.secondary, small: true))
                        }
                    }
                }

                // Section 2: Sources
                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Sources")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)

                    Picker(L("Sources"), selection: $sourceMode) {
                        Text(L("All feeds")).tag(ScheduleSourceMode.allFeeds)
                        Text(L("Selected feeds")).tag(ScheduleSourceMode.selectedFeeds)
                        Text(L("By project")).tag(ScheduleSourceMode.byProject)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: sourceMode) { _, mode in
                        if mode == .selectedFeeds, (draft?.feedIDs.isEmpty ?? true), !model.rss.feeds.isEmpty {
                            draft?.feedIDs = model.rss.feeds.filter(\.enabled).map(\.id)
                        }
                    }

                    switch sourceMode {
                    case .allFeeds:
                        let activeCount = model.rss.feeds.filter(\.enabled).count
                        Text(activeCount > 0
                             ? L("All \(activeCount) enabled RSS feeds will be included automatically.")
                             : L("No RSS feeds yet. Add some from the Feeds tab."))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)

                    case .selectedFeeds:
                        selectedFeedsSection(cfg: cfg)

                    case .byProject:
                        byProjectSection(cfg: cfg)
                    }
                }

                // Section 3: Audio format
                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Audio format")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Audio engine")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            Picker(L("Audio engine"), selection: Binding(get: { cfg.provider }, set: { draft?.provider = $0 })) {
                                Text("Google").tag("google")
                                Text("Fish Audio").tag("fish")
                            }
                            .pickerStyle(.segmented)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Voices")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            Picker(L("Voices"), selection: Binding(get: { cfg.style }, set: { draft?.style = $0 })) {
                                Text(L("Two hosts")).tag("two_hosts")
                                Text(L("Narrator")).tag("narrator")
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Language")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            let selectedLang = Podcast.SpokenLanguage.from(cfg.language ?? model.language.rawValue)
                            Menu {
                                ForEach(Podcast.SpokenLanguage.allCases) { lang in
                                    Button {
                                        draft?.language = lang.rawValue
                                    } label: {
                                        if selectedLang == lang {
                                            Label(lang.displayLabel, systemImage: "checkmark")
                                        } else {
                                            Text(lang.displayLabel)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(selectedLang.displayLabel)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .foregroundStyle(Theme.text)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Duration")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            Menu {
                                ForEach([5, 10, 15, 20], id: \.self) { m in
                                    Button {
                                        draft?.durationMinutes = m
                                    } label: {
                                        if cfg.durationMinutes == m {
                                            Label(L("\(m) min"), systemImage: "checkmark")
                                        } else {
                                            Text(L("\(m) min"))
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(L("\(cfg.durationMinutes) min"))
                                        .font(.caption.weight(.semibold))
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .foregroundStyle(Theme.text)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                            }
                        }
                    }
                }

                // Section 4: Collapsible advanced options
                Divider().overlay(Theme.border)
                DisclosureGroup(L("Advanced filtering & AI prioritization"), isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("Skip short posts (< words)"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.muted)
                                TextField("80", value: Binding(
                                    get: { cfg.minPostWords },
                                    set: { draft?.minPostWords = max(10, min(1000, $0)) }
                                ), format: .number)
                                .keyboardType(.numberPad)
                                .webField()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("Max stories"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.muted)
                                TextField("8", value: Binding(
                                    get: { cfg.maxPostsPerEpisode },
                                    set: { draft?.maxPostsPerEpisode = max(1, min(20, $0)) }
                                ), format: .number)
                                .keyboardType(.numberPad)
                                .webField()
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Custom AI prioritization prompt (on headers)"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                            TextField(L("E.g. Prioritize deep technical posts; skip promos…"), text: Binding(
                                get: { cfg.priorityPrompt },
                                set: { draft?.priorityPrompt = $0 }
                            ), axis: .vertical)
                            .lineLimit(2...4)
                            .webField()
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.text)
                .tint(Theme.accent)

                Divider().overlay(Theme.border)

                Toggle(L("Active on save"), isOn: Binding(
                    get: { cfg.enabled },
                    set: { draft?.enabled = $0 }
                ))
                .font(.subheadline)
                .tint(Theme.accent)
                .disabled(!planAllowed)

                if let error {
                    Text(error).font(.caption).foregroundStyle(Theme.danger)
                }

                Button {
                    Task { await save() }
                } label: {
                    HStack(spacing: 6) {
                        if isSaving { ProgressView().tint(.white).controlSize(.mini) }
                        Text(L("Save schedule"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.web(.primary, small: true))
                .disabled(isSaving || (sourceMode == .selectedFeeds && !model.rss.feeds.isEmpty && cfg.feedIDs.isEmpty))
            }
        )
    }

    private func selectedFeedsSection(cfg: PodcastScheduleConfig) -> some View {
        Group {
            if model.rss.feeds.isEmpty {
                Text(L("No RSS feeds available yet. Subscribe to a site or YouTube channel in the Feeds tab."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("\(cfg.feedIDs.count) / \(model.rss.feeds.count) selected"))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Button(L("Select all")) {
                            draft?.feedIDs = model.rss.feeds.map(\.id)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)

                        Button(L("Clear")) {
                            draft?.feedIDs = []
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .buttonStyle(.plain)
                        .padding(.leading, 10)
                    }

                    VStack(spacing: 0) {
                        ForEach(model.rss.feeds) { feed in
                            let checked = cfg.feedIDs.contains(feed.id)
                            HStack(spacing: 10) {
                                Button {
                                    if checked { draft?.feedIDs.removeAll { $0 == feed.id } }
                                    else { draft?.feedIDs.append(feed.id) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(checked ? Theme.accent : Theme.muted)
                                        Image(systemName: feed.kind == "youtube" ? "play.rectangle.fill" : "dot.radiowaves.up.forward")
                                            .font(.caption2)
                                            .foregroundStyle(feed.kind == "youtube" ? Theme.danger : Theme.accent)
                                        Text(feed.title)
                                            .font(.subheadline)
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if updatingFeedID == feed.id {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Menu {
                                        priorityMenuItem(feed: feed, weight: 1, title: L("Low"))
                                        priorityMenuItem(feed: feed, weight: 2, title: L("Normal"))
                                        priorityMenuItem(feed: feed, weight: 3, title: L("High"))
                                    } label: {
                                        Text(priorityLabel(feed.priorityWeight))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(feed.priorityWeight == 3 ? Theme.violet : Theme.muted)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Theme.background, in: Capsule())
                                            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 6)
                            .background(checked ? Theme.accentSoft.opacity(0.6) : Color.clear)
                            Divider().overlay(Theme.border)
                        }
                    }
                }
            }
        }
    }

    private func byProjectSection(cfg: PodcastScheduleConfig) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(L("Grouping"), selection: Binding(
                get: { cfg.groupingMode },
                set: { draft?.groupingMode = $0 }
            )) {
                Text(L("Global (1 episode)")).tag("global")
                Text(L("Per project")).tag("per_project")
            }
            .pickerStyle(.segmented)

            Picker(L("Day mode"), selection: Binding(
                get: { cfg.dayMode },
                set: { draft?.dayMode = $0 }
            )) {
                Text(L("Same every day")).tag("same_every_day")
                Text(L("Per day of week")).tag("per_day")
            }
            .pickerStyle(.segmented)

            if projects.isEmpty {
                Text(L("Create a project first, or switch to Selected feeds."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else if cfg.dayMode == "same_every_day" {
                FlowLayout(spacing: 6) {
                    ForEach(projects) { p in
                        if let pid = Int(p.id) {
                            let on = cfg.projectIDs.contains(pid)
                            Button(p.name) {
                                if on { draft?.projectIDs.removeAll { $0 == pid } }
                                else { draft?.projectIDs.append(pid) }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(on ? Theme.accent : Theme.muted)
                            .background(on ? Theme.accentSoft : Theme.background, in: Capsule())
                            .overlay(Capsule().stroke(on ? Theme.accent.opacity(0.35) : Theme.border, lineWidth: 1))
                        }
                    }
                }
            } else {
                ForEach(0..<7, id: \.self) { idx in
                    let key = String(idx)
                    let chosen = cfg.dayProjects[key] ?? []
                    VStack(alignment: .leading, spacing: 4) {
                        Text(dayNames[idx]).font(.caption.bold()).foregroundStyle(Theme.accent)
                        FlowLayout(spacing: 6) {
                            ForEach(projects) { p in
                                if let pid = Int(p.id) {
                                    let on = chosen.contains(pid)
                                    Button(p.name) {
                                        var list = draft?.dayProjects[key] ?? []
                                        if on { list.removeAll { $0 == pid } } else { list.append(pid) }
                                        draft?.dayProjects[key] = list
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(on ? Theme.accent : Theme.muted)
                                    .background(on ? Theme.accentSoft : Theme.background, in: Capsule())
                                    .overlay(Capsule().stroke(on ? Theme.accent.opacity(0.35) : Theme.border, lineWidth: 1))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func priorityMenuItem(feed: RssFeed, weight: Int, title: String) -> some View {
        Button {
            guard feed.priorityWeight != weight else { return }
            updatingFeedID = feed.id
            Task {
                defer { updatingFeedID = nil }
                _ = try? await LinksAPI.updateRssFeed(id: feed.id, priorityWeight: weight)
                await model.rss.load(model)
            }
        } label: {
            if feed.priorityWeight == weight {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private func priorityLabel(_ weight: Int) -> String {
        switch weight {
        case 1: return L("Low")
        case 3: return L("High")
        default: return L("Normal")
        }
    }

    // MARK: Helpers & Actions

    private func inferSourceMode(_ cfg: PodcastScheduleConfig) -> ScheduleSourceMode {
        if !cfg.feedIDs.isEmpty { return .selectedFeeds }
        if cfg.dayMode == "per_day" || cfg.groupingMode == "per_project" || !cfg.projectIDs.isEmpty {
            return .byProject
        }
        return .allFeeds
    }

    private func formatDays(_ days: [Int]) -> String {
        let sorted = Array(Set(days)).sorted()
        if sorted.count == 7 { return L("Every day") }
        if sorted == [0, 1, 2, 3, 4] { return L("Mon – Fri") }
        if sorted == [5, 6] { return L("Weekends") }
        if sorted.isEmpty { return L("No days") }
        return sorted.compactMap { $0 >= 0 && $0 < dayNames.count ? dayNames[$0] : nil }.joined(separator: ", ")
    }

    private func openEditorIfNeeded() {
        if !isEditing {
            if let first = schedules.first {
                startEditing(first)
            } else {
                startCreating()
            }
        }
    }

    private func startCreating() {
        let feedIDs = model.rss.feeds.filter(\.enabled).map(\.id)
        draft = PodcastScheduleConfig(
            enabled: planAllowed,
            planAllowed: planAllowed,
            timezone: TimeZone.current.identifier,
            feedIDs: feedIDs,
            language: model.language.rawValue
        )
        sourceMode = model.rss.feeds.isEmpty ? .allFeeds : .selectedFeeds
        editingID = nil
        error = nil
        feedback = nil
        withAnimation(.easeInOut(duration: 0.18)) {
            isCreatingNew = true
        }
    }

    private func startEditing(_ cfg: PodcastScheduleConfig) {
        guard let id = cfg.id else { return }
        draft = cfg
        sourceMode = inferSourceMode(cfg)
        isCreatingNew = false
        error = nil
        feedback = nil
        withAnimation(.easeInOut(duration: 0.18)) {
            editingID = id
        }
    }

    private func cancelEditing() {
        draft = nil
        error = nil
        withAnimation(.easeInOut(duration: 0.18)) {
            isCreatingNew = false
            editingID = nil
        }
    }

    private func loadSchedules() async {
        defer { isLoading = false }
        do {
            schedules = try await LinksAPI.podcastSchedules()
            if model.rss.feeds.isEmpty {
                await model.rss.load(model)
            }
        } catch {
            // ignore on older servers
        }
    }

    private func toggleEnabledOptimistic(_ cfg: PodcastScheduleConfig, next: Bool) async {
        guard let id = cfg.id, let idx = schedules.firstIndex(where: { $0.id == id }) else { return }
        let old = schedules[idx]
        var optimistic = old
        optimistic.enabled = next
        schedules[idx] = optimistic
        error = nil
        do {
            let updated = try await LinksAPI.updatePodcastSchedule(id: id, optimistic)
            if let cur = schedules.firstIndex(where: { $0.id == id }) {
                schedules[cur] = updated
            }
            feedbackScheduleID = id
            feedback = next ? L("Schedule activated") : L("Schedule paused")
        } catch {
            if let cur = schedules.firstIndex(where: { $0.id == id }) {
                schedules[cur] = old
            }
            feedbackScheduleID = id
            self.error = LinksAPI.message(for: error)
        }
    }

    private func save() async {
        guard var payload = draft else { return }
        payload.name = payload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch sourceMode {
        case .allFeeds:
            payload.feedIDs = []
            payload.projectIDs = []
            payload.dayMode = "same_every_day"
            payload.groupingMode = "global"
        case .selectedFeeds:
            payload.projectIDs = []
            payload.dayMode = "same_every_day"
            payload.groupingMode = "global"
        case .byProject:
            payload.feedIDs = []
        }

        isSaving = true
        error = nil
        feedback = nil
        defer { isSaving = false }
        do {
            if isCreatingNew {
                let created = try await LinksAPI.createPodcastSchedule(payload)
                schedules.append(created)
                feedbackScheduleID = created.id
                feedback = L("Schedule created")
            } else if let id = editingID {
                let updated = try await LinksAPI.updatePodcastSchedule(id: id, payload)
                if let idx = schedules.firstIndex(where: { $0.id == id }) {
                    schedules[idx] = updated
                }
                feedbackScheduleID = id
                feedback = L("Schedule saved")
            }
            draft = nil
            withAnimation(.easeInOut(duration: 0.18)) {
                isCreatingNew = false
                editingID = nil
            }
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func deleteSchedule(_ target: PodcastScheduleConfig) async {
        guard let id = target.id else { return }
        isDeleting = true
        error = nil
        feedback = nil
        defer {
            isDeleting = false
            pendingDelete = nil
        }
        do {
            try await LinksAPI.deletePodcastSchedule(id: id)
            schedules.removeAll { $0.id == id }
            if editingID == id {
                editingID = nil
                draft = nil
            }
            feedbackScheduleID = nil
            feedback = L("Schedule deleted")
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func runNow(_ cfg: PodcastScheduleConfig) async {
        guard let id = cfg.id else { return }
        runningID = id
        error = nil
        feedback = nil
        defer { runningID = nil }
        do {
            let res = try await LinksAPI.runPodcastScheduleNow(id: id)
            feedbackScheduleID = id
            if !res.created_podcast_ids.isEmpty {
                feedback = L("RSS briefing started")
                await onPodcastTriggered()
            } else {
                feedback = L("No new eligible RSS posts right now.")
            }
            await loadSchedules()
            await model.rss.refreshMessages()
        } catch {
            feedbackScheduleID = id
            self.error = LinksAPI.message(for: error)
        }
    }
}
