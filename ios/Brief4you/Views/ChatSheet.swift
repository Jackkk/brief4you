import SwiftUI
import UIKit

/// Grounded per-document AI chat sheet (persisted on server, supports copy & delete).
struct ChatSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let link: SavedLink

    @State private var messages: [ChatMessage] = []
    @State private var aiModel = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var input = ""
    @State private var error: String?
    @State private var copied = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !aiModel.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.violet)
                        Text(link.displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Spacer()
                        Text(aiModel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.violet)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.violetBackground, in: Capsule())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.white)
                    Divider().overlay(Theme.border)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if isLoading {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text(L("Loading conversation…"))
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 24)
                            } else if messages.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "bubble.left.and.bubble.right")
                                        .font(.largeTitle)
                                        .foregroundStyle(Theme.accent.opacity(0.6))
                                    Text(L("Ask a question about this document. The AI answers strictly from the source text and analysis."))
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.muted)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 24)
                                .padding(.top, 36)
                            } else {
                                ForEach(messages) { msg in
                                    messageBubble(msg)
                                        .id(msg.id)
                                }
                            }

                            if isSending {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(L("Thinking…"))
                                        .font(.caption)
                                        .foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                                .id("sending")
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                    .onChange(of: isSending) { _, sending in
                        if sending {
                            withAnimation { proxy.scrollTo("sending", anchor: .bottom) }
                        }
                    }
                }
                .background(Theme.background)

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.dangerBackground)
                }

                Divider().overlay(Theme.border)
                HStack(spacing: 8) {
                    TextField(L("Ask a question about this document…"), text: $input, axis: .vertical)
                        .lineLimit(1...4)
                        .webField()
                        .disabled(isSending)
                        .onSubmit {
                            Task { await send() }
                        }
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(canSend ? Theme.accent : Theme.border, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel(L("Send"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.white)
            }
            .navigationTitle(L("Chat"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Done")) { dismiss() }
                }
                if !messages.isEmpty {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            copyConversation()
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityLabel(copied ? L("Copied") : L("Copy conversation"))

                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Theme.danger)
                        }
                        .accessibilityLabel(L("Delete conversation"))
                    }
                }
            }
            .confirmationDialog(
                L("Delete this entire chat conversation?"),
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button(L("Delete"), role: .destructive) {
                    Task { await clearAll() }
                }
                Button(L("Cancel"), role: .cancel) {}
            }
        }
        .environment(\.locale, model.language.locale)
        .task { await load() }
    }

    private var canSend: Bool {
        !isSending && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func messageBubble(_ msg: ChatMessage) -> some View {
        let isUser = msg.role == "user"
        HStack {
            if isUser { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 3) {
                Text(isUser ? L("You") : "Brief4you")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isUser ? Color.white.opacity(0.8) : Theme.muted)
                if isUser {
                    Text(msg.content)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                } else {
                    MarkdownText(msg.content)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(isUser ? Theme.accent : .white, in: RoundedRectangle(cornerRadius: 13))
            .overlay(
                RoundedRectangle(cornerRadius: 13)
                    .stroke(isUser ? Color.clear : Theme.border, lineWidth: 1)
            )
            if !isUser { Spacer(minLength: 24) }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let res = try await LinksAPI.chatHistory(linkID: link.id)
            messages = res.messages
            aiModel = res.model
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func send() async {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        isSending = true
        error = nil
        input = ""
        defer { isSending = false }
        do {
            let res = try await LinksAPI.sendChatMessage(linkID: link.id, message: text)
            messages = res.messages
            aiModel = res.model
        } catch {
            self.error = LinksAPI.message(for: error)
            input = text
        }
    }

    private func copyConversation() {
        var lines = ["# \(L("Chat")) — \(link.displayName)", ""]
        for m in messages {
            lines.append(m.role == "user" ? "**\(L("You")):** \(m.content)" : "**Brief4you:** \(m.content)")
            lines.append("")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            copied = false
        }
    }

    private func clearAll() async {
        do {
            try await LinksAPI.clearChat(linkID: link.id)
            messages = []
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }
}
