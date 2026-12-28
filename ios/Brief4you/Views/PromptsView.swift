import SwiftUI

/// The "Prompts" tab (admins only): add, edit, reorder, enable/disable and delete the prompts.
struct PromptsView: View {
    @Environment(AppModel.self) private var model
    let prompts: PromptsModel

    @State private var editingID: Int?
    @State private var promptToDelete: Prompt?

    var body: some View {
        if let error = prompts.error {
            ErrorBanner(message: error) { prompts.error = nil }
        }

        Text(L("For every YouTube video, Gemini answers each enabled prompt below, in this order. Each answer becomes a section of the analysis. Changes apply to new links and when you press Re-analyze."))
            .font(.subheadline)
            .foregroundStyle(Theme.muted)

        PromptForm(submitLabel: L("Add prompt")) { title, instruction in
            await prompts.run(model) { try await LinksAPI.createPrompt(title: title, instruction: instruction) }
        }
        .card()

        if !prompts.hasLoaded {
            Text(L("Loading…"))
                .foregroundStyle(Theme.muted)
                .task { await prompts.load(model) }
        } else if prompts.prompts.isEmpty {
            Text(L("No prompts yet. Add one above."))
                .foregroundStyle(Theme.muted)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(prompts.prompts.enumerated()), id: \.element.id) { index, prompt in
                    if index > 0 {
                        Divider().overlay(Theme.border)
                    }
                    row(prompt, index: index)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
            }
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
            .disabled(prompts.isBusy)
            .confirmationDialog(
                L("Delete the prompt \"\(promptToDelete?.title ?? "")\"?"),
                isPresented: Binding(get: { promptToDelete != nil }, set: { if !$0 { promptToDelete = nil } }),
                titleVisibility: .visible,
                presenting: promptToDelete
            ) { prompt in
                Button(L("Delete"), role: .destructive) {
                    Task { await prompts.run(model) { try await LinksAPI.deletePrompt(id: prompt.id) } }
                }
                Button(L("Cancel"), role: .cancel) {}
            }
        }

        if let podcastPrompt = prompts.podcastPrompt {
            InstructionCard(
                kind: "podcastPrompt",
                title: L("Podcast script"),
                summary: L("Gemini follows this instruction to write the script of every new podcast, from the analyses of the ticked videos."),
                fieldLabel: L("Instruction for the podcast script"),
                maxLength: 8000,
                prompt: podcastPrompt,
                isSaving: prompts.isSavingPodcastPrompt,
                error: prompts.podcastPromptError
            ) { await prompts.savePodcastPrompt($0, model) }
        }

        if let chapterPrompt = prompts.chapterPrompt {
            InstructionCard(
                kind: "chapterPrompt",
                title: L("Video chapters"),
                summary: L("When a creator has not added chapters to a video, Gemini follows this instruction to write them from the transcript. Chapters already made are kept."),
                fieldLabel: L("Instruction for the chapters"),
                maxLength: 4000,
                prompt: chapterPrompt,
                isSaving: prompts.isSavingChapterPrompt,
                error: prompts.chapterPromptError
            ) { await prompts.saveChapterPrompt($0, model) }
        }

        if let display = prompts.display {
            DisplaySettingsCard(settings: display, prompts: prompts)
        }

        if prompts.voices.saved != nil {
            PodcastVoicesCard(voices: prompts.voices)
        }
    }

    @ViewBuilder
    private func row(_ prompt: Prompt, index: Int) -> some View {
        if editingID == prompt.id {
            PromptForm(
                title: prompt.title,
                instruction: prompt.instruction,
                submitLabel: L("Save"),
                onCancel: { editingID = nil }
            ) { title, instruction in
                let saved = await prompts.run(model) {
                    try await LinksAPI.updatePrompt(id: prompt.id, .init(title: title, instruction: instruction))
                }
                if saved { editingID = nil }
                return saved
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 4) {
                        Button("↑") { Task { await prompts.move(from: index, by: -1, model) } }
                            .disabled(index == 0)
                            .accessibilityLabel(L("Move up"))
                        Button("↓") { Task { await prompts.move(from: index, by: 1, model) } }
                            .disabled(index == prompts.prompts.count - 1)
                            .accessibilityLabel(L("Move down"))
                    }
                    .buttonStyle(.web(.secondary, small: true))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(prompt.title)
                            .fontWeight(.semibold)
                        Text(prompt.instruction)
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(prompt.enabled ? 1 : 0.5)
                }

                HStack(spacing: 8) {
                    Toggle(L("Enabled"), isOn: Binding(
                        get: { prompt.enabled },
                        set: { enabled in
                            Task { await prompts.run(model) { try await LinksAPI.updatePrompt(id: prompt.id, .init(enabled: enabled)) } }
                        }
                    ))
                    .toggleStyle(CheckboxToggleStyle())
                    Spacer()
                    Button(L("Edit")) { editingID = prompt.id }
                        .buttonStyle(.web(.secondary, small: true))
                    Button(L("Delete")) { promptToDelete = prompt }
                        .buttonStyle(.web(.danger, small: true))
                }
            }
        }
    }
}

/// One instruction for Gemini that the admin can change or put back to the default:
/// the podcast script, or the chapters.
private struct InstructionCard: View {
    /// Prefix of the accessibility identifiers, e.g. "podcastPrompt" → "podcastPromptField".
    let kind: String
    let title: String
    let summary: String
    let fieldLabel: String
    let maxLength: Int
    let prompt: PodcastPrompt
    let isSaving: Bool
    let error: String?
    /// Saves the text, or puts the default back when it receives nil.
    let save: (String?) async -> Bool

    @State private var text = ""
    @State private var confirmReset = false

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var saveID: String { "save" + kind.prefix(1).uppercased() + kind.dropFirst() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Text(prompt.isDefault ? L("Using the default instruction.") : L("Customised instruction."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier(kind + "State")
            }
            TextField(fieldLabel, text: $text, axis: .vertical)
                .lineLimit(4...12)
                .webField()
                .accessibilityIdentifier(kind + "Field")
            if clean.count > maxLength {
                Text(L("Too long: \(clean.count) characters, at most \(maxLength)."))
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            }
            if let error {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
            }
            HStack(spacing: 8) {
                Button(isSaving ? L("Saving…") : L("Save")) {
                    Task { await save(clean) }
                }
                .buttonStyle(.primary)
                .disabled(isSaving || clean.isEmpty || clean.count > maxLength || clean == prompt.instruction)
                .accessibilityIdentifier(saveID)
                if !prompt.isDefault {
                    Button(L("Reset to default")) { confirmReset = true }
                        .buttonStyle(.secondary)
                        .disabled(isSaving)
                        .confirmationDialog(L("Put the default instruction back?"), isPresented: $confirmReset, titleVisibility: .visible) {
                            Button(L("Reset to default"), role: .destructive) {
                                Task { await save(nil) }
                            }
                            Button(L("Cancel"), role: .cancel) {}
                        }
                }
            }
        }
        .card()
        .onAppear { text = prompt.instruction }
        .onChange(of: prompt) { _, saved in text = saved.instruction }
    }
}

/// The library's default view and picture sizes for everyone (admins only).
/// Each person can still pick another view; that choice stays on their device.
private struct DisplaySettingsCard: View {
    @Environment(AppModel.self) private var model
    let settings: DisplaySettings
    let prompts: PromptsModel

    @State private var draft = DisplaySettings.standard.changes
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Library display"))
                    .font(.headline)
                Text(L("The view everyone sees first, and the size of the pictures. Each person can still choose another view for themselves."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Text(settings.isDefault ? L("Using the default settings.") : L("Customised settings."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("displaySettingsState")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Default view"))
                    .font(.subheadline.weight(.semibold))
                Picker(L("Default view"), selection: $draft.defaultLayout) {
                    Text(L("List")).tag(LibraryLayout.list)
                    Text(L("Thumbnails")).tag(LibraryLayout.thumbnails)
                    Text(L("Gallery")).tag(LibraryLayout.gallery)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("defaultLayoutPicker")
            }

            sizeStepper(
                L("Thumbnail width in the list"),
                value: $draft.listThumbnailWidth,
                range: DisplaySettings.listRange,
                id: "listThumbnailWidth"
            )
            sizeStepper(
                L("Smallest card width in the gallery"),
                value: $draft.galleryCardMinWidth,
                range: DisplaySettings.galleryRange,
                id: "galleryCardMinWidth"
            )
            Text(L("On a narrow iPhone the gallery shows one card per row, and small pictures are kept narrow enough for the title."))
                .font(.caption)
                .foregroundStyle(Theme.muted)

            if let error = prompts.displayError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
            }
            HStack(spacing: 8) {
                Button(prompts.isSavingDisplay ? L("Saving…") : L("Save")) {
                    Task { await prompts.saveDisplay(draft, model) }
                }
                .buttonStyle(.primary)
                .disabled(prompts.isSavingDisplay || draft == settings.changes)
                .accessibilityIdentifier("saveDisplaySettings")
                if !settings.isDefault {
                    Button(L("Reset to default")) { confirmReset = true }
                        .buttonStyle(.secondary)
                        .disabled(prompts.isSavingDisplay)
                        .confirmationDialog(L("Put the default display settings back?"), isPresented: $confirmReset, titleVisibility: .visible) {
                            Button(L("Reset to default"), role: .destructive) {
                                Task { await prompts.saveDisplay(nil, model) }
                            }
                            Button(L("Cancel"), role: .cancel) {}
                        }
                }
            }
        }
        .card()
        .onAppear { draft = settings.changes }
        .onChange(of: settings) { _, saved in draft = saved.changes }
    }

    private func sizeStepper(_ label: String, value: Binding<Int>, range: ClosedRange<Int>, id: String) -> some View {
        Stepper(value: value, in: range, step: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.subheadline.weight(.semibold))
                Text(L("\(value.wrappedValue) points (\(range.lowerBound)–\(range.upperBound))"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
        }
        .accessibilityIdentifier(id)
    }
}

/// Title + instruction form, used to add a prompt and to edit one.
private struct PromptForm: View {
    @State var title = ""
    @State var instruction = ""
    let submitLabel: String
    var onCancel: (() -> Void)?
    let onSubmit: (String, String) async -> Bool

    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("Section title, e.g. Key quotes"), text: $title)
                .webField()
            TextField(
                L("Instruction for Gemini, e.g. List the 3 most memorable quotes of the video."),
                text: $instruction,
                axis: .vertical
            )
            .lineLimit(3...8)
            .webField()
            HStack(spacing: 8) {
                Button(isSaving ? L("Saving…") : submitLabel, action: submit)
                    .buttonStyle(.primary)
                    .disabled(isSaving || clean(title).isEmpty || clean(instruction).isEmpty)
                if let onCancel {
                    Button(L("Cancel"), action: onCancel)
                        .buttonStyle(.secondary)
                }
            }
        }
    }

    private func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        isSaving = true
        Task {
            let saved = await onSubmit(clean(title), clean(instruction))
            isSaving = false
            if saved && onCancel == nil {
                title = ""
                instruction = ""
            }
        }
    }
}

/// A web-style checkbox ("☑ Enabled").
private struct CheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? Theme.accent : Theme.muted)
                configuration.label
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
            }
        }
        .buttonStyle(.plain)
    }
}
