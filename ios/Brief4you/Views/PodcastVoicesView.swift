import AVFoundation
import SwiftUI

/// Prompts tab (admins only): the voice and direction sent to Google or Fish Audio with podcast scripts.
struct PodcastVoicesCard: View {
    @Environment(AppModel.self) private var model
    let voices: PodcastVoicesModel

    @State private var choosingRole: String?
    @State private var confirmReset = false

    var body: some View {
        @Bindable var voices = voices
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Podcast voices"))
                    .font(.headline)
                Text(L("The voice and the direction sent with the script to the voice service, for each language. New podcasts use them; podcasts already made keep theirs."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }

            Picker(L("Voice service"), selection: $voices.provider) {
                ForEach(Podcast.Provider.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("ttsProvider")

            HStack {
                Text(L("Language"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Menu {
                    ForEach(Podcast.SpokenLanguage.allCases) { lang in
                        Button {
                            voices.language = lang.rawValue
                        } label: {
                            if voices.language == lang.rawValue {
                                Label(lang.displayLabel, systemImage: "checkmark")
                            } else {
                                Text(lang.displayLabel)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(Podcast.SpokenLanguage.from(voices.language).displayLabel)
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(Theme.text)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                }
                .accessibilityIdentifier("ttsLanguage")
            }

            if let settings = voices.draft {
                stateLine
                ForEach(settings.orderedRoles, id: \.self) { role in
                    if let voice = settings.roles[role] {
                        roleEditor(role, voice)
                    }
                }
                if voices.provider == .fish {
                    speedEditor(settings.speed ?? 1)
                }
                details
            } else {
                Text(L("No voice settings for this service and language."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }

            if let error = voices.error {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("voicesError")
            }
            ForEach(voices.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.attention)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(warning)
                    .accessibilityIdentifier("voicesWarning")
            }

            buttons
        }
        .card()
        .disabled(voices.isSaving)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("podcastVoicesCard")
        .sheet(isPresented: Binding(get: { choosingRole != nil }, set: { if !$0 { choosingRole = nil } })) {
            if let role = choosingRole {
                VoicePickerSheet(
                    provider: voices.provider,
                    language: voices.language,
                    roleName: Self.roleName(role),
                    selectedID: voices.draft?.roles[role]?.voiceID
                ) { voice in
                    voices.setVoice(voice, for: role)
                }
            }
        }
    }

    static func roleName(_ role: String) -> String {
        switch role {
        case "narrator": L("Narrator")
        case "A": L("Host A")
        case "B": L("Host B")
        default: role
        }
    }

    @ViewBuilder
    private var stateLine: some View {
        let isDefault = voices.saved?.isDefault(voices.provider, voices.language)
        HStack(spacing: 6) {
            if let isDefault {
                Badge(text: isDefault ? L("Default voices") : L("Customised"), kind: isDefault ? .neutral : .attention)
            }
            if voices.hasChanges {
                Badge(text: L("Not saved"), kind: .attention)
                    .accessibilityIdentifier("voicesUnsaved")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voicesState")
    }

    private func roleEditor(_ role: String, _ voice: TTSRole) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.roleName(role))
                        .font(.subheadline.weight(.semibold))
                    Text(voice.displayName)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                        .accessibilityIdentifier("voiceName-\(role)")
                    if !voice.label.isEmpty, voice.label != voice.voiceID {
                        Text(voice.voiceID)
                            .font(.caption2.monospaced())
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 8)
                Button(L("Change voice")) { choosingRole = role }
                    .buttonStyle(.web(.secondary, small: true))
                    .accessibilityIdentifier("changeVoice-\(role)")
            }
            TextField(
                L("Direction, e.g. warm, calm, native accent"),
                text: Binding(
                    get: { voices.draft?.roles[role]?.style ?? "" },
                    set: { text in voices.update { $0.roles[role]?.style = text } }
                ),
                axis: .vertical
            )
            .lineLimit(1...5)
            .webField()
            .accessibilityIdentifier("voiceDirection-\(role)")
            Text(voices.provider == .google
                 ? L("Sent to Gemini as the speaking style.")
                 : L("Sent to Fish Audio in [brackets] before the text."))
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
    }

    private func speedEditor(_ speed: Double) -> some View {
        Stepper(
            value: Binding(get: { speed }, set: { value in voices.update { $0.speed = (value * 100).rounded() / 100 } }),
            in: 0.5...2.0,
            step: 0.05
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Speed: \(speed.formatted(.number.precision(.fractionLength(2)).locale(model.language.locale)))×"))
                    .font(.subheadline.weight(.semibold))
                Text(L("1 is the voice's normal pace. A slower voice makes a longer podcast."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .accessibilityIdentifier("voicesSpeed")
    }

    @ViewBuilder
    private var details: some View {
        let saved = voices.saved
        let rates = Podcast.Style.allCases.compactMap { style in
            saved?.rate(voices.provider, voices.language, style).map { (style, Int($0.rounded())) }
        }
        if !rates.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Planned speaking rate"))
                    .font(.subheadline.weight(.semibold))
                ForEach(rates, id: \.0) { style, rate in
                    Text(L("\(style.label): about \(rate) words a minute"))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("voicesRates")
        }

        ForEach(saved?.notes(voices.provider, voices.language) ?? [], id: \.self) { note in
            Label(note, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(Theme.muted)
        }

        let previews = saved?.previews(voices.provider, voices.language) ?? []
        if !previews.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text(voices.hasChanges
                         ? L("Saved settings. Save to see your changes here.")
                         : L("Sent with each piece of the script. The script itself replaces the text placeholder."))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                    ForEach(previews, id: \.style) { preview in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Podcast.Style(rawValue: preview.style)?.label ?? preview.style)
                                .font(.caption.weight(.semibold))
                            ScrollView(.horizontal) {
                                Text(preview.text)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                                    .padding(8)
                            }
                            .background(Theme.background, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Text(L("What is sent to \(voices.provider.name)"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            .tint(Theme.accent)
            .accessibilityIdentifier("voicesPreview")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        let isDefault = voices.saved?.isDefault(voices.provider, voices.language)
        HStack(spacing: 8) {
            Button(voices.isSaving ? L("Saving…") : L("Save")) {
                Task { await voices.save(model) }
            }
            .buttonStyle(.primary)
            .disabled(voices.isSaving || !voices.hasChanges)
            .accessibilityIdentifier("saveVoices")
            if voices.hasChanges {
                Button(L("Undo changes")) { voices.discardChanges() }
                    .buttonStyle(.secondary)
                    .accessibilityIdentifier("undoVoices")
            } else if isDefault == false {
                Button(L("Reset to default")) { confirmReset = true }
                    .buttonStyle(.secondary)
                    .accessibilityIdentifier("resetVoices")
                    .confirmationDialog(
                        L("Put the default voices back for \(voices.provider.name) in \(Podcast.SpokenLanguage.from(voices.language).label)?"),
                        isPresented: $confirmReset,
                        titleVisibility: .visible
                    ) {
                        Button(L("Reset to default"), role: .destructive) {
                            Task { await voices.reset(model) }
                        }
                        Button(L("Cancel"), role: .cancel) {}
                    }
            }
        }
    }
}

/// Searchable list of the service's voices for one language. Tapping a voice chooses it.
private struct VoicePickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let provider: Podcast.Provider
    let language: String
    let roleName: String
    let selectedID: String?
    let onSelect: (ProviderVoice) -> Void

    @State private var search = ""
    @State private var officialOnly = false
    @State private var list: [ProviderVoice] = []
    @State private var note: String?
    @State private var error: String?
    @State private var isLoading = true
    @State private var sample: AVPlayer?
    @State private var playingID: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(L("Official voices only"), isOn: $officialOnly)
                        .tint(Theme.accent)
                        .accessibilityIdentifier("officialVoicesOnly")
                    if let note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                Section {
                    if let error {
                        Text(error).foregroundStyle(Theme.danger)
                    } else if isLoading && list.isEmpty {
                        Text(L("Loading…")).foregroundStyle(Theme.muted)
                    } else if list.isEmpty {
                        Text(L("No voices found.")).foregroundStyle(Theme.muted)
                    }
                    ForEach(list) { voice in
                        row(voice)
                    }
                }
            }
            .searchable(text: $search, prompt: L("Search voices"))
            .navigationTitle(L("Voice for \(roleName)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
            .task(id: "\(search)|\(officialOnly)") { await load() }
            .onDisappear { sample?.pause() }
        }
        .environment(\.locale, model.language.locale)
    }

    private func load() async {
        if !search.isEmpty {
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await LinksAPI.podcastVoices(provider: provider, language: language, search: search, officialOnly: officialOnly)
            if Task.isCancelled { return }
            list = result.voices
            note = result.note
            error = nil
        } catch is CancellationError {
        } catch {
            if Task.isCancelled { return }
            self.error = model.handle(error)
        }
    }

    private func row(_ voice: ProviderVoice) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                onSelect(voice)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(voice.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        if voice.official {
                            Badge(text: L("Official"), kind: .success)
                        }
                        if voice.id == selectedID {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Theme.accent)
                                .accessibilityLabel(L("Current voice"))
                        }
                    }
                    let facts = [voice.gender, voice.languages.isEmpty ? nil : voice.languages.joined(separator: ", "), voice.author]
                        .compactMap { $0?.isEmpty == false ? $0 : nil }
                    if !facts.isEmpty {
                        Text(facts.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    if let description = voice.description, !description.isEmpty {
                        Text(description)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("voice-\(voice.id)")

            if let address = voice.sampleURL, let url = LinksAPI.sampleURL(address) {
                Button {
                    toggleSample(voice.id, url)
                } label: {
                    Image(systemName: playingID == voice.id ? "stop.circle" : "play.circle")
                        .font(.title2)
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playingID == voice.id ? L("Stop the sample") : L("Play a sample"))
            }
        }
        .padding(.vertical, 2)
    }

    private func toggleSample(_ id: String, _ url: URL) {
        sample?.pause()
        if playingID == id {
            playingID = nil
            return
        }
        let player = AVPlayer(url: url)
        sample = player
        playingID = id
        player.play()
    }
}
