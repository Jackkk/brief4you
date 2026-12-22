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

    @State private var copiedMarkdown = false
    @State private var isSharing = false
    @State private var shareFeedback: String?
    @State private var shareError: String?

    private var isAnalyzableWebURL: Bool {
        let trimmed = (link.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
    }

    var body: some View {
        if link.analysisStatus != .none || link.isPDF || isAnalyzableWebURL {
            VStack(alignment: .leading, spacing: 8) {
                DashedLine()
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isAnalyzing {
            HStack(spacing: 8) {
                ProgressView()
                Text(analyzingText)
            }
            .accessibilityIdentifier("analyzingProgress")
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
        } else {
            if link.analysisStatus == .error {
                errorRow
            }
            if let analysis = link.analysis {
                coverageNotes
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

    /// What the PDF summary couldn't take into account (pdf-api-contract §4).
    @ViewBuilder
    private var coverageNotes: some View {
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
                        Text(meta(analysis))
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

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(analysis.sections.enumerated()), id: \.offset) { index, section in
                        if index > 0 {
                            Divider().overlay(Theme.border)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.text)
                            MarkdownText(section.content)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            copyMarkdown(analysis)
                        } label: {
                            Image(systemName: copiedMarkdown ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedMarkdown ? Theme.success : Theme.text)
                                .frame(width: 32, height: 32)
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
                                .frame(width: 32, height: 32)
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
                                    .frame(width: 32, height: 32)
                                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                            }
                            .buttonStyle(.plain)
                            .disabled(isAnalyzing)
                            .accessibilityLabel(L("Re-analyze"))
                        }
                    }
                    .padding(.top, 4)

                    if let shareError {
                        Text(shareError)
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    private func copyMarkdown(_ analysis: SavedLink.Analysis) {
        var lines: [String] = []
        let title = link.displayName
        lines.append("# \(title)")
        if let url = link.url, !url.isEmpty {
            lines.append("\n\(url)")
        }
        for section in analysis.sections {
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

    private var analyzeButton: some View {
        Button(link.analysisStatus == .none ? L("Analyze") : L("Re-analyze"), action: onAnalyze)
            .buttonStyle(.web(.secondary, small: true))
            .disabled(isAnalyzing)
    }

    private func meta(_ analysis: SavedLink.Analysis) -> String {
        let pages = link.document?.analysisMode == "pages" ? L("page images read") : nil
        return [analysis.model, pages, analysis.generatedAt?.appFormatted]
            .compactMap { $0 }
            .joined(separator: " · ")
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
