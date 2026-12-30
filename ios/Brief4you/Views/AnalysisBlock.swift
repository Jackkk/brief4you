import SwiftUI
import UIKit

/// The AI analysis of a YouTube video, web article, or PDF (summary, insights, …), below a dashed line,
/// like the web app's LinkAnalysis component.
struct AnalysisBlock: View {
    let link: SavedLink
    let isAnalyzing: Bool
    /// Admins can run a fresh analysis even when one exists; other users only after an error.
    let canForceAnalysis: Bool
    @Binding var isExpanded: Bool
    let onAnalyze: () -> Void
    var targetLanguage: String? = nil
    var preferredLanguages: [String] = []
    @State private var showChat = false
    @State private var justFinished = false

    static func isAnalyzable(_ link: SavedLink) -> Bool {
        if link.analysisStatus != .none || link.isPDF { return true }
        let trimmed = (link.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
    }

    static func meta(_ analysis: SavedLink.Analysis, link: SavedLink) -> String {
        let pages = link.document?.analysisMode == "pages" ? L("page images read") : nil
        return [analysis.model, pages, analysis.generatedAt?.appFormatted]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    var body: some View {
        if Self.isAnalyzable(link) {
            VStack(alignment: .leading, spacing: 8) {
                DashedLine()
                content
            }
            .overlay(alignment: .topTrailing) {
                SparkBurstView(isActive: $justFinished, tier: .subtle)
                    .offset(x: -18, y: 18)
            }
            .onChange(of: isAnalyzing) { wasAnalyzing, nowAnalyzing in
                if wasAnalyzing && !nowAnalyzing && link.analysisStatus == .done {
                    justFinished = true
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isAnalyzing {
            ArtisanProgressView(
                steps: ArtisanStep.analysis(isPDF: link.document != nil, isYouTube: (link.url ?? "").isYouTubeURL),
                size: 40
            )
            .accessibilityIdentifier("analyzingProgress")
        } else {
            if link.analysisStatus == .error {
                errorRow
            }
            if let analysis = link.analysis {
                AnalysisCoverageNotes(link: link)
                analysisView(analysis)
            } else if link.analysisStatus == .none {
                HStack(spacing: 8) {
                    Badge(text: L("Not analysed"))
                    Spacer()
                    analyzeButton
                }
            }
        }
    }

    private var analyzingText: String {
        guard let document = link.document else {
            return (link.url ?? "").isYouTubeURL
                ? L("Getting the transcript and asking Gemini… (about 10 s)")
                : L("Reading the article and asking Gemini… (about 10 s)")
        }
        return document.textLayer == "full"
            ? L("Reading the PDF and asking Gemini… (up to a minute)")
            : L("Reading the PDF and its scanned pages… (up to a minute)")
    }

    private var errorRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Badge(text: L("Analysis failed"), kind: .danger)
            Text(link.errorReason)
                .font(.subheadline)
                .foregroundStyle(Theme.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
            analyzeButton
        }
    }

    private func analysisView(_ analysis: SavedLink.Analysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isExpanded ? .white : Theme.violet)
                        .frame(width: 28, height: 28)
                        .background(isExpanded ? Theme.violet : Theme.violetBackground, in: RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("AI Summary"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        Text(Self.meta(analysis, link: link))
                            .font(.caption2)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.violet)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    isExpanded ? Theme.violetBackground : Theme.background,
                    in: RoundedRectangle(cornerRadius: 10)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isExpanded ? Theme.violet.opacity(0.35) : Theme.border)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("analysisToggle")

            Button {
                showChat = true
            } label: {
                Label(L("Chat"), systemImage: "bubble.left.and.bubble.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Theme.accentSoft, in: Capsule())
                    .overlay(Capsule().stroke(Theme.accent.opacity(0.25)))
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showChat) {
                ChatSheet(link: link)
            }

            if isExpanded {
                AnalysisExpandedContent(
                    link: link,
                    analysis: analysis,
                    isAnalyzing: isAnalyzing,
                    canForceAnalysis: canForceAnalysis,
                    showMetaLine: false,
                    onAnalyze: onAnalyze,
                    targetLanguage: targetLanguage,
                    preferredLanguages: preferredLanguages
                )
                .padding(.top, 6)
            }
        }
    }

    private var analyzeButton: some View {
        Button(link.analysisStatus == .none ? L("Analyze") : L("Re-analyze"), action: onAnalyze)
            .buttonStyle(.web(.secondary, small: true))
            .disabled(isAnalyzing)
    }
}

/// Compact inline trigger placed on the action row between "Add to project" and "Copy link"
/// in List and Thumbnails modes so unexpanded rows need no extra summary bar row.
struct AnalysisInlineControl: View {
    let link: SavedLink
    let isAnalyzing: Bool
    @Binding var isExpanded: Bool
    let onAnalyze: () -> Void
    @State private var showChat = false
    @State private var justFinished = false

    var body: some View {
        if AnalysisBlock.isAnalyzable(link) {
            if isAnalyzing {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L("Analyzing…"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Theme.background, in: Capsule())
                .overlay(Capsule().stroke(Theme.border))
                .accessibilityIdentifier("analyzingProgress")
            } else if let analysis = link.analysis {
                HStack(spacing: 5) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.caption2.weight(.bold))
                            Text(L("AI Summary"))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(isExpanded ? .white : Theme.violet)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            isExpanded ? Theme.violet : Theme.violetBackground,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(isExpanded ? Theme.violet : Theme.violet.opacity(0.35), lineWidth: 1)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("\(L("AI Summary")), \(AnalysisBlock.meta(analysis, link: link))")
                    .accessibilityIdentifier("analysisToggle")

                    Button {
                        showChat = true
                    } label: {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 28, height: 28)
                            .background(Theme.accentSoft, in: Circle())
                            .overlay(Circle().stroke(Theme.accent.opacity(0.25)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Chat"))
                    .sheet(isPresented: $showChat) {
                        ChatSheet(link: link)
                    }
                }
            } else if link.analysisStatus == .error {
                Button(action: onAnalyze) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption2.weight(.bold))
                        Text(L("Re-analyze"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Theme.dangerBackground, in: Capsule())
                    .overlay(Capsule().stroke(Theme.danger.opacity(0.3)))
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            } else if link.analysisStatus == .none {
                Button(action: onAnalyze) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                        Text(L("Analyze"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.violet)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Theme.violetBackground, in: Capsule())
                    .overlay(Capsule().stroke(Theme.violet.opacity(0.3)))
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// Below-row expansion & warnings for compact List/Thumbnails rows (zero height when collapsed & clean).
struct AnalysisCompactFooter: View {
    let link: SavedLink
    let isAnalyzing: Bool
    let canForceAnalysis: Bool
    let isExpanded: Bool
    let onAnalyze: () -> Void
    var targetLanguage: String? = nil
    var preferredLanguages: [String] = []

    private var hasCoverageNotes: Bool {
        guard link.analysis != nil, let doc = link.document else { return false }
        return doc.analysisPagesNotCovered > 0 || doc.analysisInputTruncated
    }

    private var showErrorBanner: Bool {
        !isAnalyzing && link.analysisStatus == .error
    }

    var body: some View {
        if showErrorBanner || hasCoverageNotes || (isExpanded && link.analysis != nil) {
            VStack(alignment: .leading, spacing: 6) {
                DashedLine()
                if showErrorBanner {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Badge(text: L("Analysis failed"), kind: .danger)
                        Text(link.errorReason)
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if hasCoverageNotes {
                    AnalysisCoverageNotes(link: link)
                }
                if isExpanded, let analysis = link.analysis {
                    AnalysisExpandedContent(
                        link: link,
                        analysis: analysis,
                        isAnalyzing: isAnalyzing,
                        canForceAnalysis: canForceAnalysis,
                        showMetaLine: true,
                        onAnalyze: onAnalyze,
                        targetLanguage: targetLanguage,
                        preferredLanguages: preferredLanguages
                    )
                }
            }
        }
    }
}

/// What the PDF summary couldn't take into account (pdf-api-contract §4).
private struct AnalysisCoverageNotes: View {
    let link: SavedLink

    var body: some View {
        if let document = link.document {
            if document.analysisPagesNotCovered > 0 {
                let pages = document.analysisPagesNotCovered
                CoverageNote(
                    text: pages == 1
                        ? L("This summary leaves out 1 scanned page: the PDF is too large for Gemini to read its page images, so only its text was used.")
                        : L("This summary leaves out \(pages) scanned pages: the PDF is too large for Gemini to read its page images, so only its text was used."),
                    isWarning: true
                )
                .accessibilityIdentifier("pagesNotCoveredWarning")
            }
            if document.analysisInputTruncated {
                CoverageNote(text: L("This PDF is long: Gemini read a shortened version of every page."), isWarning: false)
            }
        }
    }
}

/// Shared expanded sections + Markdown copy / unlisted share / re-analyze controls.
private struct AnalysisExpandedContent: View {
    @State private var cardSeed: CardSeed?

    private struct CardSeed: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }
    let link: SavedLink
    let analysis: SavedLink.Analysis
    let isAnalyzing: Bool
    let canForceAnalysis: Bool
    let showMetaLine: Bool
    let onAnalyze: () -> Void
    var targetLanguage: String? = nil
    var preferredLanguages: [String] = []

    @State private var copiedMarkdown = false
    @State private var isSharing = false
    @State private var shareFeedback: String?
    @State private var shareError: String?
    @State private var translatedAnalysis: SavedLink.Analysis?
    @State private var translatingLang: String?
    @State private var translateError: String?
    @State private var didAutoTranslate = false

    private var activeAnalysis: SavedLink.Analysis {
        translatedAnalysis ?? analysis
    }

    private var activeLang: String {
        activeAnalysis.language ?? link.language ?? AppLanguage.current.rawValue
    }

    private var flagLanguages: [String] {
        var list = preferredLanguages.isEmpty ? ["en", "fr"] : preferredLanguages
        if let targetLanguage, !list.contains(targetLanguage) {
            list.append(targetLanguage)
        }
        if !list.contains(activeLang) {
            list.append(activeLang)
        }
        return list
    }

    static func flag(for code: String) -> String {
        let low = code.lowercased()
        switch low {
        case "fr", "fr-fr": return "🇫🇷"
        case "fr-ca": return "🇨🇦"
        case "en", "en-us": return "🇺🇸"
        case "en-gb": return "🇬🇧"
        case "es", "es-es": return "🇪🇸"
        case "es-la", "es-mx": return "🇲🇽"
        case "de": return "🇩🇪"
        case "it": return "🇮🇹"
        case "pt": return "🇵🇹"
        case "pt-br": return "🇧🇷"
        case "nl": return "🇳🇱"
        case "nl-be": return "🇧🇪"
        case "sv": return "🇸🇪"
        case "pl": return "🇵🇱"
        case "ja": return "🇯🇵"
        case "zh": return "🇨🇳"
        case "ko": return "🇰🇷"
        default: return "🌐"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(flagLanguages, id: \.self) { code in
                    let isActive = code == activeLang
                    Button {
                        guard !isActive, translatingLang == nil else { return }
                        Task { await translate(to: code) }
                    } label: {
                        Text(verbatim: "\(Self.flag(for: code)) \(code.uppercased())")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isActive ? .white : Theme.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isActive ? Theme.violet : Theme.background, in: Capsule())
                            .overlay(Capsule().stroke(isActive ? Theme.violet : Theme.border))
                    }
                    .buttonStyle(.plain)
                    .disabled(translatingLang != nil)
                }
                Spacer(minLength: 0)
            }

            if showMetaLine {
                let metaText = AnalysisBlock.meta(activeAnalysis, link: link)
                if !metaText.isEmpty {
                    Text(metaText)
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                }
            }

            if let translatingLang {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: AppLanguage.current == .french
                        ? "Traduction du brief (\(translatingLang.uppercased()))…"
                        : "Translating brief (\(translatingLang.uppercased()))…")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                .padding(.vertical, 6)
            } else {
                if let translateError {
                    Text(translateError)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                }

                ForEach(Array(activeAnalysis.sections.enumerated()), id: \.offset) { index, section in
                    if index > 0 {
                        Divider().overlay(Theme.border)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(section.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.text)
                            Spacer(minLength: 4)
                            Button {
                                cardSeed = CardSeed(title: section.title, text: section.content)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.caption2.weight(.bold))
                                    Text(verbatim: AppLanguage.current == .french ? "Carte" : "Share card")
                                        .font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(Theme.accentInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Theme.violetBackground, in: Capsule())
                                .overlay(Capsule().stroke(Theme.violetBorder))
                            }
                            .buttonStyle(.plain)
                        }
                        MarkdownText(section.content)
                    }
                }
                .sheet(item: $cardSeed) { seed in
                    InsightCardSheet(link: link, initialSectionTitle: seed.title, initialText: seed.text)
                }
            }

            HStack(spacing: 8) {
                Button {
                    copyMarkdown()
                } label: {
                    Image(systemName: copiedMarkdown ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(copiedMarkdown ? Theme.success : Theme.text)
                        .frame(width: 30, height: 30)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(copiedMarkdown ? Theme.success.opacity(0.4) : Theme.border))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copiedMarkdown ? L("Copied") : L("Copy Markdown"))

                if !link.isPDF {
                    Button {
                        Task { await shareBrief() }
                    } label: {
                        Group {
                            if isSharing {
                                ProgressView().scaleEffect(0.7)
                            } else {
                                Image(systemName: shareFeedback != nil ? "checkmark" : "square.and.arrow.up")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(shareFeedback != nil ? Theme.success : Theme.accent)
                            }
                        }
                        .frame(width: 30, height: 30)
                        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent.opacity(0.25)))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSharing)
                    .accessibilityLabel(shareFeedback ?? L("Share brief"))
                }

                if link.analysisStatus != .error && canForceAnalysis {
                    Button(action: onAnalyze) {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 30, height: 30)
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                    }
                    .buttonStyle(.plain)
                    .disabled(isAnalyzing)
                    .accessibilityLabel(L("Re-analyze"))
                }
            }
            .padding(.top, 2)

            if let shareError {
                Text(shareError)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            }
        }
        .task(id: "\(link.id)-\(targetLanguage ?? "")") {
            guard !didAutoTranslate,
                  let target = targetLanguage,
                  target != activeLang,
                  translatingLang == nil else { return }
            didAutoTranslate = true
            await translate(to: target)
        }
    }

    private func translate(to target: String) async {
        translatingLang = target
        translateError = nil
        defer { translatingLang = nil }
        do {
            let updated = try await LinksAPI.translateLink(id: link.id, language: target)
            if let translated = updated.analysis {
                translatedAnalysis = translated
            }
        } catch {
            translateError = LinksAPI.message(for: error)
        }
    }

    private func copyMarkdown() {
        var lines: [String] = []
        lines.append("# \(link.displayName)")
        if let url = link.url, !url.isEmpty {
            lines.append("\n\(url)")
        }
        for section in activeAnalysis.sections {
            lines.append("\n## \(section.title)\n\n\(section.content)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedMarkdown = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedMarkdown = false
        }
    }

    private func shareBrief() async {
        isSharing = true
        shareError = nil
        defer { isSharing = false }
        do {
            let info = try await LinksAPI.shareBrief(linkID: link.id)
            let fullURL = Config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + info.path
            UIPasteboard.general.string = fullURL
            shareFeedback = L("Link copied")
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                shareFeedback = nil
            }
        } catch {
            shareError = LinksAPI.message(for: error)
        }
    }
}

/// A short note on how complete a PDF summary is (orange when pages were left out).
private struct CoverageNote: View {
    let text: String
    let isWarning: Bool

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(isWarning ? Theme.attention : Theme.muted)
        }
        .font(.footnote)
        .foregroundStyle(isWarning ? Theme.text : Theme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The web app's `border-top: 1px dashed`.
private struct DashedLine: View {
    var body: some View {
        Line()
            .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .frame(height: 1)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: 0, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}
