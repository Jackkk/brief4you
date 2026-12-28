import SwiftUI

/// Unified "+ Add source" sheet matching the web app's AddSource modal:
/// YouTube video, webpage, RSS/Atom or YouTube channel feed, PDF URL, or local PDF import.
struct AddSourceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var project: Project? = nil
    var onRssAdded: ((RssFeed) -> Void)? = nil

    @State private var url = ""
    @State private var title = ""
    @State private var followAsRss = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showPDFImport = false
    @State private var selectedProjects: Set<String> = []
    @FocusState private var focusedField: Field?

    private enum Field { case url, title }

    private var trimmedURL: String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAutoRssURL: Bool {
        guard !trimmedURL.isEmpty else { return false }
        if trimmedURL.isYouTubeChannelURL { return true }
        let lower = trimmedURL.lowercased()
        return lower.hasSuffix(".xml")
            || lower.hasSuffix(".rss")
            || lower.hasSuffix(".atom")
            || lower.hasSuffix("/feed")
            || lower.hasSuffix("/feed/")
            || lower.hasSuffix("/rss")
            || lower.hasSuffix("/rss/")
    }

    private var asRss: Bool { isAutoRssURL || followAsRss }

    private var detectedBadge: (label: String, icon: String, color: Color)? {
        guard !trimmedURL.isEmpty else { return nil }
        if trimmedURL.isYouTubeURL {
            return (L("YouTube video detected"), "play.rectangle.fill", .red)
        }
        if asRss {
            return (
                trimmedURL.isYouTubeChannelURL
                    ? L("YouTube channel RSS feed detected")
                    : L("RSS / Atom feed detected"),
                "dot.radiowaves.up.forward",
                Theme.accent
            )
        }
        if trimmedURL.lowercased().split(separator: "?").first?.hasSuffix(".pdf") == true {
            return (L("Public PDF URL detected"), "doc.text.fill", Theme.accent)
        }
        return (L("Webpage link detected"), "globe", Theme.accent)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L("Paste a YouTube video/channel, webpage, RSS feed, or PDF URL — or import a local PDF."))
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)

                    Button {
                        showPDFImport = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.badge.plus")
                                .font(.title3)
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Add a PDF"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.text)
                                Text(L("Import a PDF file from your iPhone or a URL"))
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(14)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Theme.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("addPDFButton")

                    VStack(alignment: .leading, spacing: 10) {
                        TextField(L("https://… (video, webpage, or RSS / @channel)"), text: $url)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .focused($focusedField, equals: .url)
                            .onSubmit { focusedField = .title }
                            .webField()
                            .accessibilityIdentifier("urlField")

                        if let detected = detectedBadge {
                            Label(detected.label, systemImage: detected.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(detected.color)
                        }

                        if !trimmedURL.isEmpty && !trimmedURL.isYouTubeURL {
                            Toggle(L("Follow as RSS feed (auto-discover)"), isOn: Binding(
                                get: { asRss },
                                set: { followAsRss = $0 }
                            ))
                            .font(.caption)
                            .disabled(isAutoRssURL)
                        }

                        TextField(L("Title (optional)"), text: $title)
                            .submitLabel(.done)
                            .focused($focusedField, equals: .title)
                            .onSubmit(submit)
                            .webField()
                    }

                    if project == nil && !model.projects.projects.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Add to projects"))
                                .font(.subheadline.weight(.semibold))
                            ProjectChecklist(
                                projects: model.projects.projects.map(\.choice),
                                selection: $selectedProjects,
                                locked: [],
                                isDisabled: isSubmitting
                            )
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                    }

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting { ProgressView().tint(.white) }
                            Text(
                                isSubmitting
                                    ? L("Saving…")
                                    : (asRss ? L("Subscribe to RSS feed") : L("Add link"))
                            )
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.primary)
                    .disabled(isSubmitting || trimmedURL.isEmpty)
                    .accessibilityIdentifier("addLinkButton")
                }
                .padding(16)
            }
            .background(Theme.surface)
            .navigationTitle(L("Add source"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                        .disabled(isSubmitting)
                }
            }
            .onAppear {
                if let project {
                    selectedProjects = [project.id]
                }
                focusedField = .url
            }
            .sheet(isPresented: $showPDFImport) {
                PDFImportSheet(project: project)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        guard !trimmedURL.isEmpty, !isSubmitting else { return }
        focusedField = nil
        errorMessage = nil
        isSubmitting = true
        let customTitle = title.trimmingCharacters(in: .whitespaces)
        let projectIDs = project.map { [$0.id] } ?? Array(selectedProjects)

        Task {
            defer { isSubmitting = false }
            if asRss {
                do {
                    let feed = try await LinksAPI.createRssFeed(
                        url: trimmedURL,
                        title: customTitle.isEmpty ? nil : customTitle,
                        projectIDs: projectIDs
                    )
                    await model.rss.load(model)
                    onRssAdded?(feed)
                    dismiss()
                } catch {
                    errorMessage = LinksAPI.message(for: error)
                }
                return
            }

            do {
                let result = try await LinksAPI.save(trimmedURL, title: customTitle, projectIDs: projectIDs)
                await model.library.load(model, silent: true)
                if !projectIDs.isEmpty {
                    await model.projects.load(model, silent: true)
                }
                if !result.isNew {
                    model.library.notice = L("This video is already saved: here is its analysis.")
                }
                Task { await model.refreshProfile() }
                dismiss()
            } catch {
                errorMessage = model.handle(error)
            }
        }
    }
}
