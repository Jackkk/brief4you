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

struct PodcastScheduleCardView: View {
    @Environment(AppModel.self) private var model
    let projects: [Project]
    let onPodcastTriggered: () async -> Void

    @State private var isExpanded = false
    @State private var config: PodcastScheduleConfig?
    @State private var newTimeDate = Calendar.current.date(from: DateComponents(hour: 7, minute: 30)) ?? .now
    @State private var isSaving = false
    @State private var isRunning = false
    @State private var showPrioritiesHelp = false
    @State private var updatingFeedID: Int?
    @State private var feedback: String?
    @State private var error: String?

    private let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(Theme.accent)
                        Text(L("Automated RSS Podcast Schedule"))
                            .font(.headline)
                        if let config {
                            Badge(text: config.enabled ? L("Active") : L("Off"), kind: config.enabled ? .success : .neutral)
                        }
                    }
                    Text(L("Morning or evening briefings from your RSS feeds, in your local timezone."))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Button(isExpanded ? L("Hide") : L("Configure")) {
                    withAnimation { isExpanded.toggle() }
                }
                .buttonStyle(.web(.secondary, small: true))
            }

            if isExpanded, let cfg = config {
                Divider().overlay(Theme.border)

                Toggle(L("Enable scheduled auto-podcasts"), isOn: Binding(
                    get: { cfg.enabled },
                    set: { config?.enabled = $0 }
                ))
                .disabled(!cfg.planAllowed)

                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Local timezone")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    HStack(spacing: 6) {
                        TextField("Europe/Paris", text: Binding(
                            get: { cfg.timezone },
                            set: { config?.timezone = $0 }
                        ))
                        .webField()
                        Button(L("Detect")) {
                            config?.timezone = TimeZone.current.identifier
                        }
                        .buttonStyle(.web(.secondary, small: true))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Delivery times (local)")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    FlowLayout(spacing: 6) {
                        ForEach(cfg.times, id: \.self) { slot in
                            HStack(spacing: 4) {
                                Text("⏰ \(slot)").font(.caption.weight(.bold))
                                if cfg.times.count > 1 {
                                    Button {
                                        config?.times.removeAll { $0 == slot }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill").font(.caption)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(Theme.accent)
                            .background(Theme.accentSoft, in: Capsule())
                        }
                    }
                    HStack {
                        DatePicker("", selection: $newTimeDate, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                        Button(L("+ Add time")) {
                            let comps = Calendar.current.dateComponents([.hour, .minute], from: newTimeDate)
                            let slot = String(format: "%02d:%02d", comps.hour ?? 7, comps.minute ?? 30)
                            if !(config?.times.contains(slot) ?? true), (config?.times.count ?? 0) < 4 {
                                config?.times.append(slot)
                                config?.times.sort()
                            }
                        }
                        .buttonStyle(.web(.secondary, small: true))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Episode grouping")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    Picker(L("Grouping"), selection: Binding(
                        get: { cfg.groupingMode },
                        set: { config?.groupingMode = $0 }
                    )) {
                        Text(L("Global (1 podcast)")).tag("global")
                        Text(L("Per project")).tag("per_project")
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Projects & days")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    Picker(L("Day mode"), selection: Binding(
                        get: { cfg.dayMode },
                        set: { config?.dayMode = $0 }
                    )) {
                        Text(L("Same every day")).tag("same_every_day")
                        Text(L("Per day of week")).tag("per_day")
                    }
                    .pickerStyle(.segmented)

                    if cfg.dayMode == "same_every_day" {
                        FlowLayout(spacing: 6) {
                            ForEach(0..<7, id: \.self) { idx in
                                let on = cfg.activeDays.contains(idx)
                                Button(L(String.LocalizationValue(dayNames[idx]))) {
                                    if on { config?.activeDays.removeAll { $0 == idx } }
                                    else { config?.activeDays.append(idx); config?.activeDays.sort() }
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .foregroundStyle(on ? .white : Theme.text)
                                .background(on ? Theme.accent : Theme.background, in: Capsule())
                            }
                        }
                        FlowLayout(spacing: 6) {
                            ForEach(projects) { p in
                                if let pid = Int(p.id) {
                                    let on = cfg.projectIDs.contains(pid)
                                    Button(p.name) {
                                        if on { config?.projectIDs.removeAll { $0 == pid } }
                                        else { config?.projectIDs.append(pid) }
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(on ? .white : Theme.text)
                                    .background(on ? Theme.violet : Theme.background, in: Capsule())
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
                                                var list = config?.dayProjects[key] ?? []
                                                if on { list.removeAll { $0 == pid } } else { list.append(pid) }
                                                config?.dayProjects[key] = list
                                            }
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .foregroundStyle(on ? .white : Theme.text)
                                            .background(on ? Theme.violet : Theme.background, in: Capsule())
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Audio engine")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            Picker(L("Audio engine"), selection: Binding(get: { cfg.provider }, set: { config?.provider = $0 })) {
                                Text("Google").tag("google")
                                Text("Fish Audio").tag("fish")
                            }
                            .pickerStyle(.segmented)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Voices")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            Picker(L("Voices"), selection: Binding(get: { cfg.style }, set: { config?.style = $0 })) {
                                Text(L("Two hosts")).tag("two_hosts")
                                Text(L("Narrator")).tag("narrator")
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Podcast language")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            let selectedLang = Podcast.SpokenLanguage.from(cfg.language ?? model.language.rawValue)
                            Menu {
                                ForEach(Podcast.SpokenLanguage.allCases) { lang in
                                    Button {
                                        config?.language = lang.rawValue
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
                                .frame(height: 32)
                                .foregroundStyle(Theme.text)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Length")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            Menu {
                                ForEach([5, 10, 15, 20], id: \.self) { m in
                                    Button {
                                        config?.durationMinutes = m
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
                                .frame(height: 32)
                                .foregroundStyle(Theme.text)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                            }
                        }
                    }
                }

                if !model.rss.feeds.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(L("Feed priorities"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showPrioritiesHelp.toggle()
                                }
                            } label: {
                                Image(systemName: showPrioritiesHelp ? "info.circle.fill" : "info.circle")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("About feed priorities"))
                            Spacer()
                        }

                        if showPrioritiesHelp {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.violet)
                                    .padding(.top, 2)
                                Text(L("When more new RSS posts arrive than fit in one episode, AI picks the best stories from their headlines. High-priority feeds are favored over Normal and Low feeds during selection. When only a few posts arrive, all of them are included."))
                                    .font(.caption)
                                    .foregroundStyle(Theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) { showPrioritiesHelp = false }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(Theme.muted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(Theme.violetBackground, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.violet.opacity(0.25)))
                        }

                        VStack(spacing: 6) {
                            ForEach(model.rss.feeds) { feed in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Image(systemName: feed.kind == "youtube" ? "play.rectangle.fill" : "dot.radiowaves.up.forward")
                                            .font(.caption2)
                                            .foregroundStyle(feed.kind == "youtube" ? Color(hex: 0xE11D48) : Theme.accent)
                                        Text(feed.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(1)
                                        Spacer()
                                        if updatingFeedID == feed.id {
                                            ProgressView().controlSize(.mini)
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        priorityButton(feed: feed, weight: 1, title: L("Low"), tint: Theme.muted, activeBg: Color(hex: 0x475569))
                                        priorityButton(feed: feed, weight: 2, title: L("Normal"), tint: Theme.accent, activeBg: Theme.accent)
                                        priorityButton(feed: feed, weight: 3, title: L("High"), tint: Theme.violet, activeBg: Theme.violet)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Theme.background, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Custom AI prioritization prompt (on headers)")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    TextField(L("E.g. Prioritize deep technical posts; skip promos…"), text: Binding(
                        get: { cfg.priorityPrompt },
                        set: { config?.priorityPrompt = $0 }
                    ), axis: .vertical)
                    .lineLimit(2...5)
                    .webField()
                }

                if let error {
                    Text(error).font(.caption).foregroundStyle(Theme.danger)
                }
                if let feedback {
                    Text(feedback).font(.caption.weight(.semibold)).foregroundStyle(Theme.success)
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack(spacing: 6) {
                            if isSaving { ProgressView().tint(.white) }
                            Text(L("Save schedule"))
                        }
                    }
                    .buttonStyle(.web(.primary, small: true))
                    .disabled(isSaving)

                    Button {
                        Task { await runNow() }
                    } label: {
                        HStack(spacing: 6) {
                            if isRunning { ProgressView() }
                            Text(L("Run now"))
                        }
                    }
                    .buttonStyle(.web(.secondary, small: true))
                    .disabled(isRunning || !cfg.planAllowed)
                }
            }
        }
        .card()
        .task {
            await loadSchedule()
            if model.rss.openScheduleRequested {
                isExpanded = true
                model.rss.openScheduleRequested = false
            }
        }
        .onChange(of: model.rss.openScheduleRequested) { _, requested in
            if requested {
                isExpanded = true
                model.rss.openScheduleRequested = false
            }
        }
    }

    private func priorityButton(feed: RssFeed, weight: Int, title: String, tint: Color, activeBg: Color) -> some View {
        let isSelected = feed.priorityWeight == weight
        return Button {
            guard !isSelected, updatingFeedID != feed.id else { return }
            updatingFeedID = feed.id
            Task {
                defer { updatingFeedID = nil }
                _ = try? await LinksAPI.updateRssFeed(id: feed.id, priorityWeight: weight)
                await model.rss.load(model)
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? .white : tint)
                .background(isSelected ? activeBg : .white, in: RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(isSelected ? activeBg : Theme.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func loadSchedule() async {
        do {
            var loaded = try await LinksAPI.podcastSchedule()
            if loaded.timezone == "UTC" && TimeZone.current.identifier != "UTC" {
                loaded.timezone = TimeZone.current.identifier
            }
            config = loaded
            if model.rss.feeds.isEmpty { await model.rss.load(model) }
        } catch {
            // ignore on older servers
        }
    }

    private func save() async {
        guard let config else { return }
        isSaving = true
        error = nil
        feedback = nil
        defer { isSaving = false }
        do {
            self.config = try await LinksAPI.savePodcastSchedule(config)
            feedback = L("Schedule saved ✓")
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func runNow() async {
        guard let config else { return }
        isRunning = true
        error = nil
        feedback = nil
        defer { isRunning = false }
        do {
            self.config = try await LinksAPI.savePodcastSchedule(config)
            let res = try await LinksAPI.runPodcastScheduleNow()
            if !res.created_podcast_ids.isEmpty {
                feedback = L("RSS briefing started ✓")
                await onPodcastTriggered()
            } else {
                feedback = L("No new eligible RSS posts right now.")
            }
            await model.rss.refreshMessages()
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }
}
