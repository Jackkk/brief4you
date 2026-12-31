import SwiftUI
import WidgetKit

enum TimeReclaimedWindow: String, CaseIterable, Identifiable {
    case month, all
    var id: String { rawValue }
}

struct TimeReclaimedSummary {
    let window: TimeReclaimedWindow
    let totalSavedSeconds: Int
    let briefCount: Int
    let briefSavedSeconds: Int
    let podcastCount: Int
    let podcastSourceSeconds: Int
    let podcastAudioSeconds: Int
    let podcastSavedSeconds: Int
    let nextMilestoneHours: Int?
    let milestoneProgress: Double
    let reachedMilestoneHours: Int?

    static let minimumDisplaySeconds = 5 * 60
    private static let readWPM = 220.0
    private static let pdfCharsPerMinute = 1200.0
    private static let defaultVideoSeconds = 12 * 60
    private static let defaultWebSeconds = 6 * 60
    private static let milestones = [1, 5, 10, 25, 50, 100]

    var shouldShowBadge: Bool { totalSavedSeconds >= Self.minimumDisplaySeconds }

    static func formatCompact(_ totalSeconds: Int) -> String {
        let mins = max(1, Int((Double(totalSeconds) / 60.0).rounded()))
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func compute(
        links: [SavedLink],
        podcasts: [Podcast],
        window: TimeReclaimedWindow,
        now: Date = Date()
    ) -> TimeReclaimedSummary {
        let cal = Calendar(identifier: .gregorian)
        let nowComponents = cal.dateComponents([.year, .month], from: now)

        func inCurrentMonth(_ date: Date?) -> Bool {
            guard let date else { return false }
            let comps = cal.dateComponents([.year, .month], from: date)
            return comps.year == nowComponents.year && comps.month == nowComponents.month
        }

        var briefCount = 0
        var briefSaved = 0
        for link in links {
            guard link.analysisStatus == .done, let analysis = link.analysis else { continue }
            if window == .month && !inCurrentMonth(analysis.generatedAt ?? link.createdAt) { continue }
            let orig = estimateOriginalSeconds(link)
            let read = estimateReadSeconds(analysis)
            briefCount += 1
            briefSaved += max(0, orig - read)
        }

        var podcastCount = 0
        var podcastSource = 0
        var podcastAudio = 0
        for podcast in podcasts {
            guard podcast.status == .ready, let audioSec = podcast.audio?.durationSeconds, audioSec > 0 else { continue }
            if window == .month && !inCurrentMonth(podcast.completedAt ?? podcast.createdAt) { continue }
            let sources = max(1, podcast.linkCount)
            let estSource = sources * defaultVideoSeconds
            podcastCount += 1
            podcastSource += estSource
            podcastAudio += Int(audioSec.rounded())
        }

        let podcastSaved = max(0, podcastSource - podcastAudio)
        let totalSaved = briefSaved + podcastSaved

        let savedHours = Double(totalSaved) / 3600.0
        var reached: Int?
        var next: Int?
        for m in milestones {
            if savedHours >= Double(m) {
                reached = m
            } else {
                next = m
                break
            }
        }
        let base = Double(reached ?? 0)
        let progress: Double = next.map { min(1.0, max(0.0, (savedHours - base) / (Double($0) - base))) } ?? 1.0

        return TimeReclaimedSummary(
            window: window,
            totalSavedSeconds: totalSaved,
            briefCount: briefCount,
            briefSavedSeconds: briefSaved,
            podcastCount: podcastCount,
            podcastSourceSeconds: podcastSource,
            podcastAudioSeconds: podcastAudio,
            podcastSavedSeconds: podcastSaved,
            nextMilestoneHours: next,
            milestoneProgress: progress,
            reachedMilestoneHours: reached
        )
    }

    private static func estimateOriginalSeconds(_ link: SavedLink) -> Int {
        switch link.sourceType {
        case .youtube:
            if let d = link.durationSeconds, d > 0 { return d }
            return defaultVideoSeconds
        case .pdf:
            if let doc = link.document {
                if let chars = doc.textChars, chars > 0 {
                    let mins = min(180, max(3, Int((Double(chars) / pdfCharsPerMinute).rounded())))
                    return mins * 60
                }
                let pages = max(1, doc.pageCount ?? 1)
                return min(180, pages * 2) * 60
            }
            return defaultVideoSeconds
        case .web:
            return defaultWebSeconds
        }
    }

    private static func estimateReadSeconds(_ analysis: SavedLink.Analysis) -> Int {
        let words = analysis.sections.reduce(0) { sum, section in
            sum + section.content.split(whereSeparator: { $0.isWhitespace }).count
        }
        guard words > 0 else { return 90 }
        return max(30, Int((Double(words) / readWPM * 60.0).rounded()))
    }
}

/// Compact calm violet pill showing Time Reclaimed from both AI summaries and podcasts.
struct TimeReclaimedBadge: View {
    let links: [SavedLink]
    let podcasts: [Podcast]

    @State private var showSheet = false
    @State private var celebrate = false
    @State private var lastMilestone: Int?
    @State private var serverStats: ServerTimeReclaimedResponse?

    private static func fromServer(_ w: ServerTimeReclaimedWindow, fallback: TimeReclaimedWindow) -> TimeReclaimedSummary {
        TimeReclaimedSummary(
            window: w.window == "all" ? .all : fallback,
            totalSavedSeconds: w.totalSavedSeconds,
            briefCount: w.briefCount,
            briefSavedSeconds: w.briefSavedSeconds,
            podcastCount: w.podcastCount,
            podcastSourceSeconds: w.podcastSourceSeconds,
            podcastAudioSeconds: w.podcastAudioSeconds,
            podcastSavedSeconds: w.podcastSavedSeconds,
            nextMilestoneHours: w.nextMilestoneHours,
            milestoneProgress: w.milestoneProgress,
            reachedMilestoneHours: w.reachedMilestoneHours
        )
    }

    private var monthSummary: TimeReclaimedSummary {
        if let serverStats { return Self.fromServer(serverStats.month, fallback: .month) }
        return TimeReclaimedSummary.compute(links: links, podcasts: podcasts, window: .month)
    }

    private var allSummary: TimeReclaimedSummary {
        if let serverStats { return Self.fromServer(serverStats.all, fallback: .all) }
        return TimeReclaimedSummary.compute(links: links, podcasts: podcasts, window: .all)
    }

    private var badgeSummary: TimeReclaimedSummary {
        monthSummary.shouldShowBadge ? monthSummary : allSummary
    }

    var body: some View {
        if badgeSummary.shouldShowBadge {
            Button {
                showSheet = true
            } label: {
                let dur = TimeReclaimedSummary.formatCompact(badgeSummary.totalSavedSeconds)
                let label = AppLanguage.current == .french ? "\(dur) gagnés" : "\(dur) reclaimed"
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.caption2.weight(.bold))
                    Text(verbatim: label)
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.accentInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.violetBackground, in: Capsule())
                .overlay(Capsule().stroke(Theme.violetBorder))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .overlay {
                SparkBurstView(isActive: $celebrate, tier: .celebration)
            }
            .onAppear {
                lastMilestone = allSummary.reachedMilestoneHours
            }
            .task(id: "\(links.count)-\(links.filter { $0.analysisStatus == .done }.count)-\(podcasts.count)-\(podcasts.filter { $0.status == .ready }.count)") {
                if let stats = try? await LinksAPI.timeReclaimed() {
                    serverStats = stats
                    let latestPod = podcasts.first(where: { $0.status == .ready })
                    let cal = Calendar(identifier: .gregorian)
                    let briefsToday = links.filter { l in
                        guard let created = l.createdAt else { return false }
                        return cal.isDateInToday(created)
                    }.count
                    let active = stats.month.totalSavedSeconds >= 300 ? stats.month : stats.all
                    let wasPlaying = WidgetSnapshot.load()?.isPlaying
                    WidgetSnapshot.save(
                        WidgetSnapshot(
                            timeReclaimedSeconds: active.totalSavedSeconds,
                            milestoneProgress: active.milestoneProgress,
                            nextMilestoneHours: active.nextMilestoneHours,
                            latestPodcastTitle: latestPod?.title,
                            latestPodcastDurationSeconds: latestPod?.audio?.durationSeconds.map { Int($0.rounded()) },
                            latestPodcastID: latestPod?.id,
                            briefsTodayCount: briefsToday,
                            updatedAt: Date(),
                            isPlaying: wasPlaying
                        )
                    )
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            .onChange(of: allSummary.reachedMilestoneHours) { _, newMilestone in
                if let newMilestone, let prev = lastMilestone, newMilestone > prev {
                    celebrate = true
                }
                lastMilestone = newMilestone
            }
            .sheet(isPresented: $showSheet) {
                TimeReclaimedSheet(monthSummary: monthSummary, allSummary: allSummary)
                    .presentationDetents([.medium])
            }
            .accessibilityIdentifier("timeReclaimedBadge")
        }
    }
}

private struct TimeReclaimedSheet: View {
    let monthSummary: TimeReclaimedSummary
    let allSummary: TimeReclaimedSummary

    @Environment(\.dismiss) private var dismiss
    @State private var window: TimeReclaimedWindow

    init(monthSummary: TimeReclaimedSummary, allSummary: TimeReclaimedSummary) {
        self.monthSummary = monthSummary
        self.allSummary = allSummary
        _window = State(initialValue: monthSummary.shouldShowBadge ? .month : .all)
    }

    private var active: TimeReclaimedSummary {
        window == .month ? monthSummary : allSummary
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker(L("Time window"), selection: $window) {
                    Text(L("This month")).tag(TimeReclaimedWindow.month)
                    Text(L("All time")).tag(TimeReclaimedWindow.all)
                }
                .pickerStyle(.segmented)

                VStack(spacing: 4) {
                    Text(active.totalSavedSeconds > 0 ? TimeReclaimedSummary.formatCompact(active.totalSavedSeconds) : "0m")
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        .monospacedDigit()
                    Text(window == .month ? L("saved this month across your library") : L("saved across your entire library"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.accentInk)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .padding(.horizontal, 12)
                .background(Theme.violetBackground, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.violetBorder))

                HStack(spacing: 10) {
                    statBox(
                        label: L("AI Briefs"),
                        value: active.briefCount == 1 ? L("1 brief") : L("\(active.briefCount) briefs"),
                        meta: active.briefSavedSeconds > 0
                            ? L("\(TimeReclaimedSummary.formatCompact(active.briefSavedSeconds)) saved")
                            : L("No briefs yet")
                    )
                    statBox(
                        label: L("Podcasts"),
                        value: active.podcastCount == 1 ? L("1 episode") : L("\(active.podcastCount) episodes"),
                        meta: active.podcastCount > 0
                            ? L("\(TimeReclaimedSummary.formatCompact(active.podcastSavedSeconds)) saved")
                            : L("No episodes yet")
                    )
                }

                if let next = active.nextMilestoneHours {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("Next milestone: \(next)h reclaimed"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text("\(Int((active.milestoneProgress * 100).rounded()))%")
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.accent)
                        }
                        ProgressView(value: active.milestoneProgress)
                            .tint(Theme.accent)
                    }
                }

                Text(L("Estimated from video durations, PDF pages, and ~220 wpm reading speed."))
                    .font(.caption2)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)

                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle(L("Time reclaimed"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }

    private func statBox(label: String, value: String, meta: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(Theme.muted)
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.text)
                .monospacedDigit()
            Text(meta)
                .font(.caption2)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
    }
}
