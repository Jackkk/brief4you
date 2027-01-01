import AVFoundation
import Speech
import SwiftUI

/// Speech-to-text helper using Apple's native Speech framework + AVAudioEngine.
/// Requests BOTH Microphone and Speech Recognition permissions and configures audio
/// off the main thread so the sheet UI never freezes.
@MainActor
@Observable
final class TopicSpeechRecognizer {
    var isRecording = false
    var errorMessage: String?

    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var startGeneration = 0

    func toggle(localeID: String, onText: @escaping @MainActor (String) -> Void) {
        if isRecording {
            stop()
            return
        }
        start(localeID: localeID, onText: onText)
    }

    func start(localeID: String, onText: @escaping @MainActor (String) -> Void) {
        errorMessage = nil
        startGeneration += 1
        let gen = startGeneration

        Task {
            // 1. Request microphone permission first (never touch inputNode without it).
            let micGranted = await AVAudioApplication.requestRecordPermission()
            guard gen == startGeneration else { return }
            guard micGranted else {
                errorMessage = L("Allow Microphone access in Settings to dictate a topic.")
                return
            }

            // 2. Request speech recognition permission via a nonisolated helper (callback runs off main thread).
            let speechStatus = await Self.requestSpeechAuthorization()
            guard gen == startGeneration else { return }
            guard speechStatus == .authorized else {
                errorMessage = L("Allow Speech Recognition in Settings to dictate a topic.")
                return
            }

            // 3. Activate audio session off the main thread so sheet animations/taps never block.
            let normalizedLocale = Self.speechLocaleID(localeID)
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: normalizedLocale))
                ?? SFSpeechRecognizer(locale: AppLanguage.current.locale),
                  recognizer.isAvailable else {
                errorMessage = L("Speech recognition isn't available right now.")
                return
            }

            let sessionError: String? = await Self.activateAudioSession()
            guard gen == startGeneration else { return }
            if let sessionError {
                errorMessage = sessionError
                return
            }

            // 4. Start a fresh AVAudioEngine with validated input format.
            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                errorMessage = L("No microphone input is available.")
                return
            }

            let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
            recognitionRequest.shouldReportPartialResults = true
            self.request = recognitionRequest
            self.audioEngine = engine

            // Install the tap from a nonisolated helper so Swift 6 doesn't assert main-queue execution
            // on CoreAudio's realtime input thread.
            Self.installAudioTap(on: inputNode, format: format, request: recognitionRequest)

            engine.prepare()
            do {
                try engine.start()
            } catch {
                inputNode.removeTap(onBus: 0)
                self.audioEngine = nil
                self.request = nil
                errorMessage = L("Couldn't start the microphone.")
                return
            }

            isRecording = true
            // Start recognitionTask from a nonisolated helper so Speech's background callback
            // doesn't trip Swift 6's main-queue assertion.
            task = Self.startRecognitionTask(recognizer: recognizer, request: recognitionRequest) { [weak self] text, done in
                Task { @MainActor in
                    guard let self, gen == self.startGeneration else { return }
                    if let text, !text.isEmpty {
                        onText(text)
                    }
                    if done {
                        self.stop()
                    }
                }
            }
        }
    }

    func stop() {
        startGeneration += 1
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if let engine = audioEngine {
            audioEngine = nil
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        isRecording = false
        Self.deactivateAudioSession()
    }

    private nonisolated static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private nonisolated static func activateAudioSession() async -> String? {
        await Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
                try session.setActive(true, options: .notifyOthersOnDeactivation)
                return nil
            } catch {
                return L("Couldn't start the microphone.")
            }
        }.value
    }

    private nonisolated static func deactivateAudioSession() {
        Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private nonisolated static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        handler: @escaping @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let done = (result?.isFinal ?? false) || error != nil
            handler(text, done)
        }
    }

    private static func speechLocaleID(_ code: String) -> String {
        switch code {
        case "en": "en-US"
        case "fr": "fr-FR"
        case "it": "it-IT"
        case "pt": "pt-PT"
        case "de": "de-DE"
        case "sv": "sv-SE"
        case "pl": "pl-PL"
        case "es-LA": "es-419"
        default: code
        }
    }
}

/// On-the-fly topic podcast sheet: speak or type any topic, then confirm duration, language flags,
/// 1 or 2 narrators, and speech speed (all remembered in UserDefaults).
struct TopicPodcastSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let podcasts: PodcastModel
    let startWithVoice: Bool

    @State private var topic = ""
    @State private var showOptionsStep = false
    @State private var duration: Int = {
        let saved = UserDefaults.standard.integer(forKey: "brief4you_topic_duration")
        return Podcast.lengths.contains(saved) ? saved : 5
    }()
    @State private var languageCode: String = UserDefaults.standard.string(forKey: "brief4you_topic_lang") ?? ""
    @State private var style: Podcast.Style = {
        let raw = UserDefaults.standard.string(forKey: "brief4you_topic_style") ?? ""
        return Podcast.Style(rawValue: raw) ?? .twoHosts
    }()
    @State private var speed: Double = {
        let saved = UserDefaults.standard.double(forKey: "brief4you_podcast_speed")
        return Podcast.speeds.contains(saved) ? saved : 1.0
    }()

    @State private var speech = TopicSpeechRecognizer()
    @State private var estimate: TopicPodcastEstimate?
    @State private var isEstimating = false
    @State private var isCreating = false
    @State private var errorMessage: String?

    private var selectedLanguage: Podcast.SpokenLanguage {
        if !languageCode.isEmpty, let exact = Podcast.SpokenLanguage(rawValue: languageCode) {
            return exact
        }
        return podcasts.effectiveLanguage(model)
    }

    private var trimmedTopic: String {
        topic.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !showOptionsStep {
                        promptStep
                    } else {
                        optionsStep
                    }

                    if let msg = errorMessage ?? speech.errorMessage {
                        Text(msg)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding()
            }
            .navigationTitle(showOptionsStep ? L("Episode options") : L("Podcast on anything"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(showOptionsStep ? L("Back") : L("Cancel")) {
                        if showOptionsStep {
                            showOptionsStep = false
                        } else {
                            speech.stop()
                            dismiss()
                        }
                    }
                    .disabled(isCreating)
                }
            }
            .task {
                if startWithVoice {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    speech.start(localeID: selectedLanguage.rawValue) { text in
                        topic = text
                    }
                }
            }
            .onDisappear {
                speech.stop()
            }
        }
    }

    private var promptStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Speak or type any topic. Next, choose duration, language, narrators, and speed."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)

            ZStack(alignment: .topLeading) {
                if topic.isEmpty {
                    Text(L("e.g. Explain quantum computing simply…"))
                        .font(.body)
                        .foregroundStyle(Theme.muted.opacity(0.65))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $topic)
                    .frame(minHeight: 110)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
            }

            HStack(spacing: 12) {
                Button {
                    speech.toggle(localeID: selectedLanguage.rawValue) { text in
                        topic = text
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                        Text(speech.isRecording ? L("Stop listening") : L("Speak"))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.web(speech.isRecording ? .primary : .secondary, small: false))
                .accessibilityIdentifier("topicVoiceButton")

                Button {
                    speech.stop()
                    showOptionsStep = true
                    Task { await fetchEstimate() }
                } label: {
                    HStack(spacing: 6) {
                        Text(L("Next"))
                        Image(systemName: "arrow.right")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.web(.primary, small: false))
                .disabled(trimmedTopic.count < 2)
                .accessibilityIdentifier("topicNextButton")
            }

            if speech.isRecording {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(Theme.violet)
                        .symbolEffect(.pulse)
                    Text(L("Listening…"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.violet)
                }
            }
        }
    }

    private var optionsStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("“\(trimmedTopic)”")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .lineLimit(3)

            // Duration
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Duration"))
                    .font(.subheadline.weight(.semibold))
                Picker(L("Duration"), selection: $duration) {
                    ForEach(Podcast.lengths, id: \.self) { m in
                        Text(L("\(m) min")).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: duration) {
                    UserDefaults.standard.set(duration, forKey: "brief4you_topic_duration")
                    Task { await fetchEstimate() }
                }
            }

            // Language (flags)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Language"))
                    .font(.subheadline.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Podcast.SpokenLanguage.allCases) { lang in
                            let selected = selectedLanguage == lang
                            Button {
                                languageCode = lang.rawValue
                                UserDefaults.standard.set(lang.rawValue, forKey: "brief4you_topic_lang")
                                Task { await fetchEstimate() }
                            } label: {
                                Text("\(lang.flag) \(lang.rawValue.uppercased())")
                                    .font(.footnote.weight(selected ? .bold : .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(selected ? Theme.violet : Theme.background, in: Capsule())
                                    .foregroundStyle(selected ? .white : Theme.text)
                                    .overlay(Capsule().stroke(selected ? Theme.violet : Theme.border))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // 1 or 2 narrators
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Narrators"))
                    .font(.subheadline.weight(.semibold))
                Picker(L("Narrators"), selection: $style) {
                    ForEach(Podcast.Style.allCases, id: \.self) { s in
                        Text(s.label).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: style) {
                    UserDefaults.standard.set(style.rawValue, forKey: "brief4you_topic_style")
                    Task { await fetchEstimate() }
                }
            }

            // Speech speed (0.8, 0.9, 1, 1.1, 1.2)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Speech speed"))
                    .font(.subheadline.weight(.semibold))
                Picker(L("Speech speed"), selection: $speed) {
                    ForEach(Podcast.speeds, id: \.self) { s in
                        Text(Podcast.speedLabel(s)).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: speed) {
                    podcasts.speed = speed
                    Task { await fetchEstimate() }
                }
            }

            // Grounding & cost line
            HStack {
                let grounded = estimate?.searchGrounded ?? podcasts.options?.topicSearchGrounded ?? false
                Text(grounded ? L("🔎 Web search grounding enabled") : L("Knowledge mode"))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                Spacer()
                if isEstimating {
                    ProgressView().scaleEffect(0.75)
                } else if let maxUSD = estimate?.estimatedMaxUSD {
                    Text(L("≤ $\(String(format: "%.2f", maxUSD))"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.muted)
                }
            }

            Button {
                Task { await generate() }
            } label: {
                HStack(spacing: 8) {
                    if isCreating {
                        ProgressView().tint(.white)
                    }
                    Text(isCreating ? L("Starting…") : L("Generate podcast"))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.web(.primary, small: false))
            .disabled(isCreating || (estimate != nil && !estimate!.canGenerate))
            .accessibilityIdentifier("topicGenerateButton")
        }
    }

    private func fetchEstimate() async {
        guard trimmedTopic.count >= 2 else { return }
        isEstimating = true
        defer { isEstimating = false }
        let req = TopicPodcastRequest(
            topic: trimmedTopic,
            style: style,
            minutes: duration,
            language: selectedLanguage.rawValue,
            speed: speed
        )
        do {
            estimate = try await LinksAPI.estimateTopicPodcast(req)
            if let est = estimate, !est.canGenerate, let msg = est.message {
                errorMessage = msg
            } else {
                errorMessage = nil
            }
        } catch {
            estimate = nil
        }
    }

    private func generate() async {
        guard trimmedTopic.count >= 2, !isCreating else { return }
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        podcasts.speed = speed
        UserDefaults.standard.set(duration, forKey: "brief4you_topic_duration")
        UserDefaults.standard.set(selectedLanguage.rawValue, forKey: "brief4you_topic_lang")
        UserDefaults.standard.set(style.rawValue, forKey: "brief4you_topic_style")
        let req = TopicPodcastRequest(
            topic: trimmedTopic,
            style: style,
            minutes: duration,
            language: selectedLanguage.rawValue,
            speed: speed
        )
        do {
            _ = try await podcasts.createTopicPodcast(req, model)
            dismiss()
        } catch {
            errorMessage = model.handle(error)
        }
    }
}
