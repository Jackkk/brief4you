import SwiftUI
import UIKit

enum InsightCardLayout: String, CaseIterable, Identifiable {
    case landscape, square, vertical
    var id: String { rawValue }

    var size: CGSize {
        switch self {
        case .landscape: CGSize(width: 1200, height: 675)
        case .square: CGSize(width: 1080, height: 1080)
        case .vertical: CGSize(width: 1080, height: 1350)
        }
    }

    var label: String {
        switch self {
        case .landscape: "16:9 · X"
        case .square: "1:1 · LinkedIn"
        case .vertical: "4:5 · Mobile"
        }
    }
}

enum InsightCardTheme: String, CaseIterable, Identifiable {
    case violet, light, midnight, lavender
    var id: String { rawValue }

    var bgTop: Color {
        switch self {
        case .violet: Color(hex: 0x5722B8)
        case .light: .white
        case .midnight: Color(hex: 0x141320)
        case .lavender: Color(hex: 0xF5F1FF)
        }
    }

    var bgBottom: Color {
        switch self {
        case .violet: Color(hex: 0x341078)
        case .light: Color(hex: 0xF6F4FF)
        case .midnight: Color(hex: 0x0B0B11)
        case .lavender: Color(hex: 0xE9E0FF)
        }
    }

    var text: Color {
        switch self {
        case .violet: .white
        case .light: Color(hex: 0x111318)
        case .midnight: Color(hex: 0xF8F7FC)
        case .lavender: Color(hex: 0x24114E)
        }
    }

    var muted: Color {
        switch self {
        case .violet: .white.opacity(0.78)
        case .light: Color(hex: 0x5A6070)
        case .midnight: Color(hex: 0xE2DFF0).opacity(0.7)
        case .lavender: Color(hex: 0x544180)
        }
    }

    var eyebrowBg: Color {
        switch self {
        case .violet: .white.opacity(0.16)
        case .light: Color(hex: 0xF3EEFF)
        case .midnight: Color(hex: 0x7C4DFF).opacity(0.24)
        case .lavender: Color(hex: 0x5722B8).opacity(0.1)
        }
    }

    var eyebrowText: Color {
        switch self {
        case .violet: Color(hex: 0xF3EEFF)
        case .light: Color(hex: 0x461999)
        case .midnight: Color(hex: 0xDDD6FE)
        case .lavender: Color(hex: 0x461999)
        }
    }

    var accentLine: Color {
        switch self {
        case .violet: Color(hex: 0xC4B5FD)
        case .light: Color(hex: 0x5722B8)
        case .midnight: Color(hex: 0x7C4DFF)
        case .lavender: Color(hex: 0x5722B8)
        }
    }

    var badgeBg: Color {
        switch self {
        case .violet: .white.opacity(0.18)
        case .light: Color(hex: 0xF3EEFF)
        case .midnight: Color(hex: 0x7C4DFF).opacity(0.24)
        case .lavender: Color(hex: 0x5722B8)
        }
    }

    var badgeText: Color {
        switch self {
        case .violet: .white
        case .light: Color(hex: 0x3B1385)
        case .midnight: Color(hex: 0xEDE9FE)
        case .lavender: .white
        }
    }

    var swatchColor: Color {
        switch self {
        case .violet: Color(hex: 0x5722B8)
        case .light: .white
        case .midnight: Color(hex: 0x141320)
        case .lavender: Color(hex: 0xEDE9FE)
        }
    }
}

struct ExtractedInsight: Identifiable {
    let id = UUID()
    let sectionTitle: String
    let text: String

    static func stripMarkdown(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"\*\*(.*?)\*\*"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"__(.*?)__"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\*(.*?)\*"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"`(.*?)`"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^([-*•]|\d+\.)\s+"#, with: "", options: .regularExpression)
        return s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Future-proof extractor: dynamically reads ALL sections regardless of prompt names.
    static func from(_ link: SavedLink) -> [ExtractedInsight] {
        var results: [ExtractedInsight] = []
        for section in link.analysis?.sections ?? [] {
            let lines = section.content.components(separatedBy: .newlines)
            var bullets: [String] = []
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.range(of: #"^([-*•]|\d+\.)\s+"#, options: .regularExpression) != nil {
                    let clean = stripMarkdown(trimmed)
                    if clean.count >= 20 { bullets.append(clean) }
                }
            }
            if !bullets.isEmpty {
                for b in bullets { results.append(ExtractedInsight(sectionTitle: section.title, text: b)) }
            } else {
                let whole = stripMarkdown(section.content)
                if whole.count >= 16 {
                    results.append(ExtractedInsight(sectionTitle: section.title, text: whole))
                }
            }
        }
        return results
    }
}

private struct InsightCardGraphic: View {
    let text: String
    let eyebrow: String
    let sourceTitle: String
    let layout: InsightCardLayout
    let theme: InsightCardTheme
    let isFrench: Bool

    var body: some View {
        let size = layout.size
        let pad: CGFloat = layout == .landscape ? 72 : 82
        let fontSize: CGFloat = {
            let len = text.count
            if layout == .landscape {
                return len > 240 ? 30 : (len > 150 ? 38 : 48)
            }
            return len > 260 ? 34 : (len > 160 ? 44 : 54)
        }()

        ZStack {
            LinearGradient(colors: [theme.bgTop, theme.bgBottom], startPoint: .topLeading, endPoint: .bottomTrailing)

            VStack(alignment: .leading, spacing: 0) {
                Text((eyebrow.isEmpty ? (isFrench ? "IDÉE CLÉ" : "KEY INSIGHT") : eyebrow).uppercased())
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.eyebrowText)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(theme.eyebrowBg, in: Capsule())

                RoundedRectangle(cornerRadius: 3)
                    .fill(theme.accentLine)
                    .frame(width: 56, height: 6)
                    .padding(.top, 30)

                Spacer(minLength: 20)

                Text(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? (isFrench ? "Votre idée clé ici…" : "Your key insight here…")
                     : text)
                    .font(.system(size: fontSize, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.text)
                    .lineSpacing(fontSize * 0.22)
                    .minimumScaleFactor(0.55)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 20)

                Rectangle()
                    .fill(theme == .light ? Color.black.opacity(0.1) : Color.white.opacity(0.18))
                    .frame(height: 2)
                    .padding(.bottom, 20)

                HStack(spacing: 16) {
                    Text(verbatim: (isFrench ? "Inspiré de : " : "Inspired by: ") + sourceTitle)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 12)
                    Text(verbatim: "Briefed with Brief4you")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(theme.badgeText)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(theme.badgeBg, in: Capsule())
                        .fixedSize()
                }
            }
            .padding(pad)
        }
        .frame(width: size.width, height: size.height)
    }
}

struct InsightCardSheet: View {
    let link: SavedLink
    let initialSectionTitle: String?
    let initialText: String?

    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var text: String
    @State private var eyebrow: String
    // Default: Brand Violet + Landscape 16:9 (best for X).
    @State private var layout: InsightCardLayout = .landscape
    @State private var theme: InsightCardTheme = .violet
    @State private var shareItem: SharePayload?

    private let insights: [ExtractedInsight]
    private var isFrench: Bool { AppLanguage.current == .french }
    private var sourceTitle: String { link.title ?? link.document?.filename ?? link.url ?? "Brief4you" }

    init(link: SavedLink, initialSectionTitle: String? = nil, initialText: String? = nil) {
        self.link = link
        self.initialSectionTitle = initialSectionTitle
        self.initialText = initialText
        let extracted = ExtractedInsight.from(link)
        self.insights = extracted
        let cleaned = initialText.map(ExtractedInsight.stripMarkdown)
        let matchedIndex = cleaned.flatMap { c in
            extracted.firstIndex(where: { $0.text == c || $0.text.contains(String(c.prefix(32))) })
        } ?? 0
        _index = State(initialValue: matchedIndex)
        _text = State(initialValue: cleaned ?? extracted.first?.text ?? "")
        _eyebrow = State(initialValue: initialSectionTitle ?? extracted.first?.sectionTitle ?? (AppLanguage.current == .french ? "Idée clé" : "Key insight"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Live scaled preview
                    GeometryReader { geo in
                        let cardSize = layout.size
                        let scale = min(geo.size.width / cardSize.width, 250 / cardSize.height)
                        InsightCardGraphic(
                            text: text,
                            eyebrow: eyebrow,
                            sourceTitle: sourceTitle,
                            layout: layout,
                            theme: theme,
                            isFrench: isFrench
                        )
                        .scaleEffect(scale)
                        .frame(width: cardSize.width * scale, height: cardSize.height * scale)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
                        .frame(width: geo.size.width, height: cardSize.height * scale)
                    }
                    .frame(height: layout == .landscape ? 200 : 250)

                    // Editable text + carousel arrows
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(verbatim: isFrench ? "TEXTE DE LA CARTE" : "CARD TEXT")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Theme.muted)
                            Spacer()
                            if insights.count > 1 {
                                HStack(spacing: 8) {
                                    Button { cycle(-1) } label: {
                                        Image(systemName: "chevron.left")
                                    }
                                    .buttonStyle(.plain)
                                    Text("\(index + 1) / \(insights.count)")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                    Button { cycle(1) } label: {
                                        Image(systemName: "chevron.right")
                                    }
                                    .buttonStyle(.plain)
                                }
                                .foregroundStyle(Theme.accent)
                            }
                        }
                        TextEditor(text: $text)
                            .font(.subheadline)
                            .frame(minHeight: 84, maxHeight: 130)
                            .padding(8)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                    }

                    // Layout picker
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: isFrench ? "FORMAT" : "LAYOUT")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.muted)
                        HStack(spacing: 8) {
                            ForEach(InsightCardLayout.allCases) { item in
                                Button {
                                    layout = item
                                } label: {
                                    Text(item.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(layout == item ? .white : Theme.text)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(layout == item ? Theme.accent : Theme.surface, in: Capsule())
                                        .overlay(Capsule().stroke(layout == item ? Theme.accent : Theme.border))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Theme picker
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: isFrench ? "COULEUR" : "THEME")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.muted)
                        HStack(spacing: 12) {
                            ForEach(InsightCardTheme.allCases) { item in
                                Button {
                                    theme = item
                                } label: {
                                    Circle()
                                        .fill(item.swatchColor)
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().stroke(theme == item ? Theme.accent : Theme.border, lineWidth: theme == item ? 3 : 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button {
                        shareCard()
                    } label: {
                        Label(
                            isFrench ? "Partager vers X, LinkedIn, WhatsApp…" : "Share to X, LinkedIn, WhatsApp…",
                            systemImage: "square.and.arrow.up"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.primary)
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(isFrench ? "Carte à partager" : "Insight card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .sheet(item: $shareItem) { payload in
                ActivitySheet(items: [payload.image, payload.caption])
            }
        }
    }

    private func cycle(_ delta: Int) {
        guard !insights.isEmpty else { return }
        index = (index + delta + insights.count) % insights.count
        text = insights[index].text
        eyebrow = insights[index].sectionTitle
    }

    @MainActor
    private func shareCard() {
        let graphic = InsightCardGraphic(
            text: text,
            eyebrow: eyebrow,
            sourceTitle: sourceTitle,
            layout: layout,
            theme: theme,
            isFrench: isFrench
        )
        let renderer = ImageRenderer(content: graphic)
        renderer.scale = 1.0
        guard let image = renderer.uiImage else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = trimmed.count > 180 ? String(trimmed.prefix(177)) + "…" : trimmed
        let from = isFrench ? "Inspiré de « \(sourceTitle) »" : "Inspired by “\(sourceTitle)”"
        let caption = "\(preview)\n\n— \(from) · Brief4you"
        shareItem = SharePayload(image: image, caption: caption)
    }
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let image: UIImage
    let caption: String
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
