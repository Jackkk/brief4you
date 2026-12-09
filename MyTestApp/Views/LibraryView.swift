import SwiftUI

/// The "Links" tab: add a link, then the list of saved links with their AI analysis.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let library: LibraryModel

    @State private var url = ""
    @State private var title = ""
    @FocusState private var focusedField: Field?

    private enum Field { case url, title }

    var body: some View {
        if let error = library.error {
            ErrorBanner(message: error) { library.error = nil }
        }

        addForm

        if library.isAdding {
            HStack(spacing: 8) {
                ProgressView()
                Text(L("Saving and analysing the video (transcript + Gemini)… this takes about 10 seconds."))
            }
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
        }

        if let notice = library.notice {
            NoticeView(text: notice)
        }

        if !library.hasLoaded {
            if library.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading… (the free server can take up to a minute to wake up)"))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            }
        } else if library.links.isEmpty {
            Text(L("No links yet. Share a video from your phone or add one above."))
                .foregroundStyle(Theme.muted)
        } else {
            linkList
        }

        Color.clear.frame(height: 0)
            .task {
                if !library.hasLoaded { await library.load(model) }
            }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("https://…"), text: $url)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focusedField, equals: .url)
                .onSubmit { focusedField = .title }
                .webField()
                .accessibilityIdentifier("urlField")
            TextField(L("Title (optional)"), text: $title)
                .submitLabel(.done)
                .focused($focusedField, equals: .title)
                .onSubmit(add)
                .webField()
            Button(library.isAdding ? L("Saving…") : L("Add link"), action: add)
                .buttonStyle(.primary)
                .disabled(library.isAdding || url.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("addLinkButton")
        }
        .card()
    }

    private var linkList: some View {
        VStack(spacing: 0) {
            ForEach(Array(library.links.enumerated()), id: \.element.id) { index, link in
                if index > 0 {
                    Divider().overlay(Theme.border)
                }
                LinkRow(link: link, library: library)
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }

    private func add() {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !library.isAdding else { return }
        focusedField = nil
        Task {
            if await library.add(url: trimmed, title: title.trimmingCharacters(in: .whitespaces), model) {
                url = ""
                title = ""
            }
        }
    }
}

/// One saved link: title (opens the video), address, date, Delete, and the analysis below.
private struct LinkRow: View {
    @Environment(AppModel.self) private var model
    let link: SavedLink
    let library: LibraryModel

    @State private var confirmDelete = false
    @State private var highlight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    titleView
                    if let title = link.title, !title.isEmpty, let url = link.url {
                        Text(url)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                    if let date = link.createdAt {
                        Text(L("Added \(date.appFormatted)"))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(L("Delete")) { confirmDelete = true }
                    .buttonStyle(.web(.danger, small: true))
            }

            AnalysisBlock(
                link: link,
                isAnalyzing: library.analyzingIDs.contains(link.id),
                canForceAnalysis: model.isAdmin,
                isExpanded: Binding(
                    get: { library.expandedIDs.contains(link.id) },
                    set: { open in
                        if open { library.expandedIDs.insert(link.id) } else { library.expandedIDs.remove(link.id) }
                    }
                ),
                onAnalyze: { Task { await library.analyze(link, model) } }
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(highlight ? Theme.highlight : .white)
        .confirmationDialog(L("Delete this link?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Delete"), role: .destructive) {
                Task { await library.delete(link, model) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(link.url ?? "")
        }
        .onAppear(perform: flashIfNew)
        .onChange(of: library.highlightedID) { _, _ in flashIfNew() }
    }

    @ViewBuilder
    private var titleView: some View {
        let text = Text(link.title.flatMap { $0.isEmpty ? nil : $0 } ?? link.url ?? "")
            .fontWeight(.semibold)
            .foregroundStyle(Theme.accent)
        if let address = link.url, let url = URL(string: address) {
            Link(destination: url) { text.multilineTextAlignment(.leading) }
        } else {
            text
        }
    }

    /// Yellow background fading out, like the web app, for the link just added.
    private func flashIfNew() {
        guard library.highlightedID == link.id else { return }
        highlight = true
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 2.5)) { highlight = false }
        }
    }
}
