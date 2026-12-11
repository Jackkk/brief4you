import SwiftUI

/// A project as a checklist row needs it; filled from the server's project list.
nonisolated struct ProjectChoice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

/// Tick boxes to put a video in several projects (or none).
/// `locked` projects already hold the video: they stay ticked and can't be unticked here,
/// so adding to projects never removes the video from another one.
struct ProjectChecklist: View {
    let projects: [ProjectChoice]
    @Binding var selection: Set<String>
    var locked: Set<String> = []
    var isDisabled = false
    var identifierPrefix = "project"

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                if index > 0 {
                    Divider().overlay(Theme.border)
                }
                row(project)
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }

    private func row(_ project: ProjectChoice) -> some View {
        let isLocked = locked.contains(project.id)
        let isOn = isLocked || selection.contains(project.id)
        return Button {
            if selection.contains(project.id) {
                selection.remove(project.id)
            } else {
                selection.insert(project.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isOn ? Theme.accent : Theme.muted)
                Text(project.name)
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isLocked {
                    Text(L("Already in it"))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLocked || isDisabled)
        .accessibilityIdentifier("\(identifierPrefix)-\(project.name)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(isLocked ? L("Already in it") : "")
    }
}

/// A text field and a "Create" button to make a new project on the spot.
struct NewProjectField: View {
    @Binding var name: String
    let isBusy: Bool
    let onCreate: (String) async -> Void

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField(L("New project name"), text: $name)
                .submitLabel(.done)
                .onSubmit(create)
                .webField()
                .accessibilityIdentifier("newProjectField")
            Button(L("Create"), action: create)
                .buttonStyle(.web(.secondary, small: false))
                .disabled(isBusy || trimmed.isEmpty)
                .accessibilityIdentifier("createProjectButton")
        }
    }

    private func create() {
        let value = trimmed
        guard !value.isEmpty, !isBusy else { return }
        Task { await onCreate(value) }
    }
}

/// Lays out small views in rows, wrapping to the next line when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                let fitted = CGSize(width: min(size.width, bounds.width), height: size.height)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - fitted.height) / 2), proposal: ProposedViewSize(fitted))
                x += fitted.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let itemWidth = min(size.width, width)
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
