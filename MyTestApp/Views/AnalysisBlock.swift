import SwiftUI

/// The AI analysis of a YouTube video or a PDF (summary, insights, …), below a dashed line,
/// like the web app's LinkAnalysis component.
struct AnalysisBlock: View {
    let link: SavedLink
    let isAnalyzing: Bool
    /// Admins can run a fresh analysis even when one exists; other users only after an error.
    let canForceAnalysis: Bool
    @Binding var isExpanded: Bool
    let onAnalyze: () -> Void

    var body: some View {
        if link.analysisStatus != .none || link.isPDF || (link.url ?? "").isYouTubeURL {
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
            return L("Getting the transcript and asking Gemini… (about 10 s)")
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
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 12)
                    Badge(text: L("AI analysis"), kind: .success)
                    Text(meta(analysis))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("analysisToggle")

            if isExpanded {
                ForEach(Array(analysis.sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.title)
                            .font(.headline)
                        MarkdownText(section.content)
                    }
                    .padding(.top, 10)
                }
                if link.analysisStatus != .error && canForceAnalysis {
                    analyzeButton
                        .padding(.top, 12)
                }
            }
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
