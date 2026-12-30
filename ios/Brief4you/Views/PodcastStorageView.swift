import SwiftUI

/// WhatsApp-style local storage manager for downloaded podcast MP3s on this iPhone.
/// Deleting files here never deletes podcasts from Brief4you's server.
struct PodcastStorageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var files: [PodcastFiles.DownloadedFile] = []
    @State private var confirmDeleteAll = false

    private var isFrench: Bool { AppLanguage.current == .french }
    private var totalBytes: Int64 { files.reduce(0) { $0 + $1.sizeBytes } }

    private func displayTitle(for file: PodcastFiles.DownloadedFile) -> String {
        if let pod = model.podcasts.podcasts.first(where: { $0.id == file.id }) {
            return pod.title
        }
        // Fallback: strip trailing " (<id>).mp3"
        let base = (file.fileName as NSString).deletingPathExtension
        if let range = base.range(of: " (\(file.id))", options: .backwards) {
            return String(base[..<range.lowerBound])
        }
        return base
    }

    var body: some View {
        NavigationStack {
            List {
                // Hero summary
                Section {
                    VStack(spacing: 6) {
                        Text(PodcastFiles.formattedSize(totalBytes))
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                            .foregroundStyle(Theme.accent)
                            .monospacedDigit()
                        Text(
                            isFrench
                                ? "\(files.count) \(files.count <= 1 ? "épisode téléchargé" : "épisodes téléchargés") sur cet iPhone"
                                : "\(files.count) \(files.count == 1 ? "episode downloaded" : "episodes downloaded") on this iPhone"
                        )
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .listRowBackground(Theme.violetBackground)
                }

                // Reassuring message
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Text(
                            isFrench
                                ? "Supprimer un téléchargement retire uniquement le fichier audio de cet iPhone. Vos podcasts restent toujours dans l’application et peuvent être retéléchargés à tout moment."
                                : "Deleting a download only removes the audio file from this iPhone. Your podcasts always remain in Brief4you and can be re-downloaded anytime."
                        )
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }

                // Downloaded episodes list (largest first)
                Section(isFrench ? "Fichiers locaux (du plus lourd au plus léger)" : "Local files (largest first)") {
                    if files.isEmpty {
                        Text(isFrench ? "Aucun podcast téléchargé sur cet iPhone." : "No podcasts downloaded on this iPhone.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.muted)
                    } else {
                        ForEach(files) { file in
                            HStack(spacing: 12) {
                                Image(systemName: "waveform.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayTitle(for: file))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(2)
                                    Text(PodcastFiles.formattedSize(file.sizeBytes))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Theme.muted)
                                        .monospacedDigit()
                                }
                                Spacer(minLength: 4)
                                Button(role: .destructive) {
                                    deleteOne(file.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.subheadline)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(isFrench ? "Supprimer la copie locale" : "Delete local copy")
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    deleteOne(file.id)
                                } label: {
                                    Label(L("Delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                if !files.isEmpty {
                    Section {
                        Button(role: .destructive) {
                            confirmDeleteAll = true
                        } label: {
                            HStack {
                                Spacer()
                                Label(
                                    isFrench ? "Supprimer tous les téléchargements" : "Delete all downloads",
                                    systemImage: "trash.fill"
                                )
                                .font(.subheadline.weight(.semibold))
                                Spacer()
                            }
                        }
                    }
                }
            }
            .navigationTitle(isFrench ? "Stockage podcasts" : "Podcast storage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .onAppear { reload() }
            .confirmationDialog(
                isFrench
                    ? "Supprimer les \(files.count) fichiers locaux (\(PodcastFiles.formattedSize(totalBytes))) ? Vos podcasts resteront disponibles dans Brief4you."
                    : "Delete all \(files.count) local files (\(PodcastFiles.formattedSize(totalBytes)))? Your podcasts will remain available in Brief4you.",
                isPresented: $confirmDeleteAll,
                titleVisibility: .visible
            ) {
                Button(isFrench ? "Tout supprimer de l’iPhone" : "Delete all from iPhone", role: .destructive) {
                    deleteAll()
                }
                Button(L("Cancel"), role: .cancel) {}
            }
        }
    }

    private func reload() {
        files = PodcastFiles.allDownloaded()
    }

    private func deleteOne(_ id: String) {
        if model.player.track?.id == id {
            model.player.stop()
        }
        PodcastFiles.delete(id)
        model.podcasts.refreshSaved()
        withAnimation(.easeOut(duration: 0.2)) {
            reload()
        }
    }

    private func deleteAll() {
        model.player.stop()
        PodcastFiles.deleteAll()
        model.podcasts.refreshSaved()
        withAnimation(.easeOut(duration: 0.2)) {
            reload()
        }
    }
}
