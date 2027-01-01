import AppIntents
import SwiftUI
import WidgetKit

// MARK: - User-Configurable Theme ("Edit Widget")

enum WidgetThemeOption: String, AppEnum {
    case auto
    case dark
    case light
    case violet

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Theme" }

    static var caseDisplayRepresentations: [WidgetThemeOption: DisplayRepresentation] {
        [
            .auto: "Auto (System)",
            .dark: "Dark",
            .light: "Light",
            .violet: "Violet",
        ]
    }
}

struct Brief4youWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Brief4you Widget" }
    static var description: IntentDescription {
        "Choose a theme. Buttons: ▶ Play podcast · + Brief copied link · Library · Podcasts."
    }

    @Parameter(title: "Theme", default: .auto)
    var theme: WidgetThemeOption
}

// MARK: - Timeline

struct Brief4youEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let theme: WidgetThemeOption
}

struct Brief4youTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Brief4youEntry {
        Brief4youEntry(date: Date(), snapshot: .placeholder, theme: .auto)
    }

    func snapshot(for configuration: Brief4youWidgetIntent, in context: Context) async -> Brief4youEntry {
        let data = WidgetSnapshot.load() ?? .placeholder
        return Brief4youEntry(date: Date(), snapshot: data, theme: configuration.theme)
    }

    func timeline(for configuration: Brief4youWidgetIntent, in context: Context) async -> Timeline<Brief4youEntry> {
        let data = WidgetSnapshot.load() ?? .placeholder
        let entry = Brief4youEntry(date: Date(), snapshot: data, theme: configuration.theme)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        return Timeline(entries: [entry], policy: .after(nextUpdate))
    }
}

// MARK: - Resolved Palette

private struct WidgetPalette {
    let background: AnyShapeStyle
    let primaryText: Color
    let secondaryText: Color
    let trackBg: Color
    let progressFill: Color
    let railBg: Color
    let railBorder: Color
    let accentDot: Color

    static func resolve(_ option: WidgetThemeOption, systemScheme: ColorScheme) -> WidgetPalette {
        let effective: WidgetThemeOption = {
            if option != .auto { return option }
            return systemScheme == .dark ? .dark : .light
        }()
        switch effective {
        case .dark:
            return WidgetPalette(
                background: AnyShapeStyle(Color(red: 0.11, green: 0.11, blue: 0.13)),
                primaryText: Color(red: 0.96, green: 0.96, blue: 0.98),
                secondaryText: Color.white.opacity(0.66),
                trackBg: Color.white.opacity(0.16),
                progressFill: Color(red: 0.49, green: 0.30, blue: 1.0),
                railBg: Color.white.opacity(0.04),
                railBorder: Color.white.opacity(0.14),
                accentDot: Color(red: 0.77, green: 0.71, blue: 0.99)
            )
        case .violet:
            return WidgetPalette(
                background: AnyShapeStyle(
                    LinearGradient(
                        colors: [
                            Color(red: 0.34, green: 0.13, blue: 0.72),
                            Color(red: 0.20, green: 0.06, blue: 0.47),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                ),
                primaryText: .white,
                secondaryText: Color.white.opacity(0.76),
                trackBg: Color.white.opacity(0.22),
                progressFill: Color(red: 0.77, green: 0.71, blue: 0.99),
                railBg: Color.white.opacity(0.09),
                railBorder: Color.white.opacity(0.22),
                accentDot: Color(red: 0.95, green: 0.93, blue: 1.0)
            )
        default: // .light
            return WidgetPalette(
                background: AnyShapeStyle(Color.white),
                primaryText: Color(red: 0.07, green: 0.07, blue: 0.09),
                secondaryText: Color(red: 0.39, green: 0.42, blue: 0.48),
                trackBg: Color(red: 0.91, green: 0.90, blue: 0.95),
                progressFill: Color(red: 0.34, green: 0.13, blue: 0.72),
                railBg: Color(red: 0.97, green: 0.97, blue: 0.99),
                railBorder: Color(red: 0.89, green: 0.90, blue: 0.93),
                accentDot: Color(red: 0.34, green: 0.13, blue: 0.72)
            )
        }
    }
}

// MARK: - Formatting Helpers

private func formatReclaimed(_ totalSeconds: Int) -> String {
    let mins = max(0, Int((Double(totalSeconds) / 60.0).rounded()))
    if mins < 60 { return "\(mins)m" }
    let h = mins / 60
    let m = mins % 60
    return m == 0 ? "\(h)h" : "\(h)h \(m)m"
}

private func formatDuration(_ seconds: Int?) -> String {
    guard let seconds, seconds > 0 else { return "" }
    let m = seconds / 60
    let s = seconds % 60
    return s == 0 ? "\(m)m" : "\(m)m \(s)s"
}

// MARK: - Welcoming Artisan (static WidgetKit pose)

private struct WelcomingArtisanView: View {
    var size: CGFloat = 40
    let isVioletTheme: Bool

    var body: some View {
        Canvas { ctx, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 64.0
            ctx.scaleBy(x: scale, y: scale)

            let bodyColor = isVioletTheme ? Color.white : Color(red: 0.34, green: 0.13, blue: 0.72)
            let feetColor = isVioletTheme ? Color(red: 0.85, green: 0.79, blue: 1.0) : Color(red: 0.23, green: 0.07, blue: 0.52)
            let featureColor = isVioletTheme ? Color(red: 0.34, green: 0.13, blue: 0.72) : Color.white
            let haloColor = isVioletTheme ? Color.white.opacity(0.16) : Color(red: 0.95, green: 0.93, blue: 1.0)
            let sparkColor = isVioletTheme ? Color(red: 0.95, green: 0.93, blue: 1.0) : Color(red: 0.49, green: 0.30, blue: 1.0)
            let sparkSoft = isVioletTheme ? Color.white.opacity(0.72) : Color(red: 0.65, green: 0.55, blue: 0.98)

            // Halo & ground shadow
            ctx.fill(Path(ellipseIn: CGRect(x: 4, y: 4, width: 56, height: 56)), with: .color(haloColor))
            ctx.fill(Path(ellipseIn: CGRect(x: 17, y: 50, width: 28, height: 6)), with: .color(bodyColor.opacity(0.16)))

            // Torso
            ctx.fill(Path(roundedRect: CGRect(x: 20, y: 34, width: 16, height: 15), cornerRadius: 7), with: .color(bodyColor))
            // Feet
            ctx.fill(Path(ellipseIn: CGRect(x: 20.7, y: 48.4, width: 6.6, height: 4.2)), with: .color(feetColor))
            ctx.fill(Path(ellipseIn: CGRect(x: 28.7, y: 48.4, width: 6.6, height: 4.2)), with: .color(feetColor))
            // Head
            ctx.fill(Path(ellipseIn: CGRect(x: 18.5, y: 14.5, width: 19, height: 19)), with: .color(bodyColor))
            // Sheen
            var sheen = Path()
            sheen.move(to: CGPoint(x: 22, y: 20))
            sheen.addQuadCurve(to: CGPoint(x: 33, y: 19.4), control: CGPoint(x: 27.5, y: 16.8))
            ctx.stroke(sheen, with: .color(featureColor.opacity(0.45)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            // Eyes
            ctx.fill(Path(ellipseIn: CGRect(x: 25.0, y: 23.0, width: 3.0, height: 3.0)), with: .color(featureColor))
            ctx.fill(Path(ellipseIn: CGRect(x: 30.0, y: 23.0, width: 3.0, height: 3.0)), with: .color(featureColor))
            // Welcoming smile
            var smile = Path()
            smile.move(to: CGPoint(x: 26.2, y: 28.2))
            smile.addQuadCurve(to: CGPoint(x: 31.8, y: 28.2), control: CGPoint(x: 29.0, y: 31.0))
            ctx.stroke(smile, with: .color(featureColor), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            // Raised welcoming arm
            var arm = Path()
            arm.move(to: CGPoint(x: 35.5, y: 39.0))
            arm.addQuadCurve(to: CGPoint(x: 45.0, y: 31.0), control: CGPoint(x: 41.5, y: 36.5))
            ctx.stroke(arm, with: .color(bodyColor), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: 42.8, y: 28.8, width: 4.4, height: 4.4)), with: .color(sparkColor))
            // Tiny welcoming sparks
            ctx.fill(Path(ellipseIn: CGRect(x: 44.5, y: 15.5, width: 5.0, height: 5.0)), with: .color(sparkColor))
            ctx.fill(Path(ellipseIn: CGRect(x: 50.0, y: 22.0, width: 3.6, height: 3.6)), with: .color(sparkSoft))
            ctx.fill(Path(ellipseIn: CGRect(x: 12.5, y: 17.5, width: 3.2, height: 3.2)), with: .color(sparkColor))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Shared Brand B Tile

private struct BrandBMark: View {
    var size: CGFloat = 46

    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: "BrandMark", withExtension: "png"),
               let uiImage = UIImage(contentsOfFile: url.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color(red: 0.34, green: 0.13, blue: 0.72)
                    Text(verbatim: "B")
                        .font(.system(size: size * 0.56, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.26)
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
    }
}

// MARK: - Widget View

struct Brief4youWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: Brief4youEntry

    private var palette: WidgetPalette {
        WidgetPalette.resolve(entry.theme, systemScheme: colorScheme)
    }

    var body: some View {
        Group {
            if family == .systemSmall {
                smallLayout
            } else {
                mediumLayout
            }
        }
        .containerBackground(for: .widget) {
            Rectangle().fill(palette.background)
        }
    }

    // 4×2 Tesla-Inspired Layout
    private var mediumLayout: some View {
        let s = entry.snapshot
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(formatReclaimed(s.timeReclaimedSeconds))
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .foregroundStyle(palette.primaryText)
                            .monospacedDigit()
                        Text("reclaimed")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                    }

                    // Battery-style milestone progress bar
                    HStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(palette.trackBg)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(palette.progressFill)
                                    .frame(width: max(4, geo.size.width * min(1, max(0, s.milestoneProgress))))
                            }
                        }
                        .frame(width: 66, height: 9)

                        if let next = s.nextMilestoneHours {
                            Text("\(Int((s.milestoneProgress * 100).rounded()))% to \(next)h")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        }
                    }

                    // Latest podcast status line
                    HStack(spacing: 5) {
                        let playing = s.isPlaying == true
                        Image(systemName: playing ? "waveform" : "circle.fill")
                            .font(.system(size: playing ? 9 : 6, weight: .bold))
                            .foregroundStyle(playing ? palette.progressFill : palette.accentDot)
                        if let title = s.latestPodcastTitle, !title.isEmpty {
                            let dur = formatDuration(s.latestPodcastDurationSeconds)
                            let label = playing
                                ? "Playing · \(title)"
                                : (dur.isEmpty ? title : "\(title) · \(dur)")
                            Text(label)
                                .font(.caption2.weight(playing ? .semibold : .medium))
                                .foregroundStyle(playing ? palette.progressFill : palette.primaryText.opacity(0.86))
                                .lineLimit(1)
                        } else {
                            Text("Ready for your next brief")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer(minLength: 4)

                // Welcoming artisan + Hero B logo button (opens app)
                VStack(alignment: .trailing, spacing: 6) {
                    Link(destination: URL(string: "brief4you://open")!) {
                        HStack(spacing: 6) {
                            WelcomingArtisanView(size: 40, isVioletTheme: entry.theme == .violet)
                            BrandBMark(size: 48)
                        }
                    }
                    Text(s.briefsTodayCount == 1 ? "1 brief today" : "\(s.briefsTodayCount) briefs today")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                }
            }

            // Bottom Tesla-style 4-button segmented rail
            let playing = s.isPlaying == true
            HStack(spacing: 0) {
                Button(intent: PlayPodcastIntent(podcastID: s.latestPodcastID)) {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(playing ? palette.progressFill : palette.primaryText.opacity(0.88))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "Pause podcast" : "Play latest podcast")
                railDivider
                railButton(icon: "mic.fill", url: "brief4you://create-podcast?voice=1", label: "Speak a podcast topic")
                railDivider
                railButton(icon: "plus", url: "brief4you://add", label: "Brief copied link")
                railDivider
                railButton(icon: "books.vertical.fill", url: "brief4you://library", label: "Library")
                railDivider
                railButton(icon: "headphones", url: "brief4you://podcasts", label: "Podcasts")
            }
            .frame(height: 40)
            .background(palette.railBg, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(palette.railBorder, lineWidth: 1))
        }
    }

    // 2×2 Small Matching Tesla Grammar
    private var smallLayout: some View {
        let s = entry.snapshot
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(formatReclaimed(s.timeReclaimedSeconds))
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundStyle(palette.primaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text("reclaimed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer(minLength: 4)
                Link(destination: URL(string: "brief4you://open")!) {
                    BrandBMark(size: 30)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(palette.trackBg)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(palette.progressFill)
                            .frame(width: max(4, geo.size.width * min(1, max(0, s.milestoneProgress))))
                    }
                }
                .frame(height: 8)

                if let title = s.latestPodcastTitle, !title.isEmpty {
                    Text("▶ \(title)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.primaryText.opacity(0.85))
                        .lineLimit(1)
                } else {
                    Text("\(s.briefsTodayCount) briefs today")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }

            let playing = s.isPlaying == true
            HStack(spacing: 0) {
                Button(intent: PlayPodcastIntent(podcastID: s.latestPodcastID)) {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(playing ? palette.progressFill : palette.primaryText.opacity(0.88))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "Pause podcast" : "Play latest podcast")
                railDivider
                railButton(icon: "mic.fill", url: "brief4you://create-podcast?voice=1", label: "Speak a podcast topic")
                railDivider
                railButton(icon: "plus", url: "brief4you://add", label: "Brief copied link")
            }
            .frame(height: 34)
            .background(palette.railBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.railBorder, lineWidth: 1))
        }
    }

    private func railButton(icon: String, url: String, label: String) -> some View {
        Link(destination: URL(string: url)!) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.primaryText.opacity(0.88))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel(label)
    }

    private var railDivider: some View {
        Rectangle()
            .fill(palette.railBorder)
            .frame(width: 1, height: 22)
    }
}

// MARK: - Widget & Bundle

struct Brief4youWidget: Widget {
    let kind: String = "Brief4youWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: Brief4youWidgetIntent.self,
            provider: Brief4youTimelineProvider()
        ) { entry in
            Brief4youWidgetView(entry: entry)
        }
        .configurationDisplayName("Brief4you")
        .description("Time reclaimed & latest podcast. Buttons: ▶ Play · + Brief link · Library · Podcasts.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct Brief4youWidgetBundle: WidgetBundle {
    var body: some Widget {
        Brief4youWidget()
    }
}
