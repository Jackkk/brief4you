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
            PodcastPromptCard(prompt: podcastPrompt, prompts: prompts)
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

/// How Gemini writes podcast scripts: one instruction for every podcast (admins only).
private struct PodcastPromptCard: View {
    @Environment(AppModel.self) private var model
    let prompt: PodcastPrompt
    let prompts: PromptsModel

    @State private var text = ""
    @State private var confirmReset = false

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Podcast script"))
                    .font(.headline)
                Text(L("Gemini follows this instruction to write the script of every new podcast, from the analyses of the ticked videos."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                Text(prompt.isDefault ? L("Using the default instruction.") : L("Customised instruction."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("podcastPromptState")
            }
            TextField(L("Instruction for the podcast script"), text: $text, axis: .vertical)
                .lineLimit(4...12)
                .webField()
                .accessibilityIdentifier("podcastPromptField")
            if let error = prompts.podcastPromptError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
            }
            HStack(spacing: 8) {
                Button(prompts.isSavingPodcastPrompt ? L("Saving…") : L("Save")) {
                    Task { await prompts.savePodcastPrompt(clean, model) }
                }
                .buttonStyle(.primary)
                .disabled(prompts.isSavingPodcastPrompt || clean.isEmpty || clean.count > 8000 || clean == prompt.instruction)
                .accessibilityIdentifier("savePodcastPrompt")
                if !prompt.isDefault {
                    Button(L("Reset to default")) { confirmReset = true }
                        .buttonStyle(.secondary)
                        .disabled(prompts.isSavingPodcastPrompt)
                        .confirmationDialog(L("Put the default instruction back?"), isPresented: $confirmReset, titleVisibility: .visible) {
                            Button(L("Reset to default"), role: .destructive) {
                                Task { await prompts.savePodcastPrompt(nil, model) }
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
