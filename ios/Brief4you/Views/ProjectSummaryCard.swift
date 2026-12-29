import SwiftUI

/// The combined summary of a project, written on demand from the analyses of its videos.
/// Shows when it was last refreshed and warns when the videos changed since.
struct ProjectSummaryCard: View {
    /// Markdown, or nil when no summary was generated yet.
    let content: String?
    let lastRefreshed: Date?
    /// How many video analyses the summary was written from.
    let sourceCount: Int?
    /// The analyses were too long together and were shortened.
    let inputTruncated: Bool
    let isStale: Bool
    let isGenerating: Bool
    /// False while the project has no analysed video to summarise.
    let canGenerate: Bool
    let errorMessage: String?
    let onGenerate: () -> Void
    @State private var celebrate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("Project summary"))
                    .font(.headline)
                statusBadge
                Spacer(minLength: 0)
            }

            if let lastRefreshed {
                Text(refreshLine(lastRefreshed))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("summaryLastRefreshed")
            }

            if isStale, content != nil, !isGenerating {
                Text(L("Videos, documents or their analyses changed since this summary was written. Update it to include them."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.attention)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.attentionBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.attention.opacity(0.35)))
            }

            if let errorMessage, !isGenerating {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
            }

            if isGenerating {
                ArtisanProgressView(steps: ArtisanStep.projectSummary, size: 44)
            } else if let content {
                MarkdownText(content)
                if inputTruncated {
                    Text(L("The analyses were long, so each one was shortened before writing this summary."))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            } else {
                Text(canGenerate
                     ? L("No summary yet. Generate one from the analyses of the videos and documents in this project.")
                     : L("Add analysed videos or documents to this project to generate a summary."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }

            if canGenerate || content != nil {
                Button(content == nil ? L("Generate summary") : L("Update summary"), action: onGenerate)
                    .buttonStyle(.web(content == nil || isStale ? .primary : .secondary, small: true))
                    .disabled(isGenerating || !canGenerate)
                    .accessibilityIdentifier("generateSummaryButton")
            }
        }
        .card()
        .overlay(alignment: .topTrailing) {
            SparkBurstView(isActive: $celebrate, tier: .celebration)
                .offset(x: -28, y: 20)
        }
        .onChange(of: isGenerating) { wasGenerating, nowGenerating in
            if wasGenerating && !nowGenerating && content != nil && errorMessage == nil {
                celebrate = true
            }
        }
    }

    private func refreshLine(_ date: Date) -> String {
        let refreshed = L("Last refreshed \(date.appFormatted)")
        guard let sourceCount else { return refreshed }
        let sources = sourceCount == 1 ? L("from 1 source") : L("from \(sourceCount) sources")
        return refreshed + " · " + sources
    }

    @ViewBuilder
    private var statusBadge: some View {
        if content == nil {
            Badge(text: L("Not generated"))
        } else if isStale {
            Badge(text: L("Needs update"), kind: .attention)
        } else {
            Badge(text: L("Up to date"), kind: .success)
        }
    }
}
