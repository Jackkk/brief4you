import SwiftUI

/// The picture of a saved item, 16:9: the video's thumbnail from YouTube, or a drawn placeholder for
/// PDFs, web pages and videos without a thumbnail yet. Videos and PDFs show a play button that opens
/// the player or the PDF viewer.
struct MediaThumbnail: View {
    enum Size { case small, large }

    let link: SavedLink
    var size: Size = .small
    let onOpen: () -> Void

    private var canOpen: Bool { link.isVideo || link.isPDF }

    var body: some View {
        if canOpen {
            Button(action: onOpen) { picture }
                .buttonStyle(ThumbnailButtonStyle())
                .accessibilityLabel(PlayButton.label(link))
                .accessibilityHint(link.isPDF ? L("Opens the PDF") : L("Plays the video"))
                .accessibilityIdentifier("playButton")
        } else if let address = link.url, let url = URL(string: address) {
            Link(destination: url) { picture }
                .accessibilityLabel(L("Open the page: \(link.displayName)"))
        } else {
            picture.accessibilityHidden(true)
        }
    }

    private var picture: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let thumbnail = link.thumbnailURL {
                    AsyncImage(url: thumbnail, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .overlay {
                if canOpen {
                    playBadge
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let duration = link.durationSeconds {
                    Text(TimeText.clock(duration))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        .padding(5)
                        .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border.opacity(0.6)))
            .contentShape(Rectangle())
    }

    private var playBadge: some View {
        let diameter: CGFloat = size == .large ? 52 : 32
        return Image(systemName: "play.fill")
            .font(.system(size: diameter * 0.4, weight: .bold))
            .foregroundStyle(.white)
            .offset(x: diameter * 0.04)
            .frame(width: diameter, height: diameter)
            .background(Theme.accent.opacity(0.92), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: size == .large ? 2 : 1.5))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var placeholder: some View {
        if link.isPDF {
            ZStack(alignment: .bottomLeading) {
                Theme.noticeBackground
                Image(systemName: "doc.richtext")
                    .font(.system(size: size == .large ? 64 : 34, weight: .light))
                    .foregroundStyle(Theme.accent.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if size == .large, let pages = link.document?.pageCount {
                    Text(pages == 1 ? L("PDF · 1 page") : L("PDF · \(pages) pages"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(8)
                } else {
                    Text(L("PDF"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(6)
                }
            }
        } else if link.isVideo {
            ZStack {
                Color(hex: 0x24292F)
                Image(systemName: "play.rectangle")
                    .font(.system(size: size == .large ? 56 : 28, weight: .light))
                    .foregroundStyle(.white.opacity(0.25))
            }
        } else {
            ZStack(alignment: .bottomLeading) {
                Theme.badgeBackground
                Image(systemName: "globe")
                    .font(.system(size: size == .large ? 56 : 28, weight: .light))
                    .foregroundStyle(Theme.muted.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let host = link.url.flatMap(URL.init(string:))?.host() {
                    Text(host.replacingOccurrences(of: "www.", with: ""))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .padding(6)
                }
            }
        }
    }
}

/// The round play button next to a title in the plain list (no pictures).
struct PlayButton: View {
    let link: SavedLink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: 1)
                .frame(width: 32, height: 32)
                .background(Theme.accent, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ThumbnailButtonStyle())
        .padding(.vertical, -6)
        .padding(.horizontal, -6)
        .accessibilityLabel(Self.label(link))
        .accessibilityHint(link.isPDF ? L("Opens the PDF") : L("Plays the video"))
        .accessibilityIdentifier("playButton")
    }

    /// "Play the video: <title>" / "Read the PDF: <title>"
    static func label(_ link: SavedLink) -> String {
        link.isPDF ? L("Read the PDF: \(link.displayName)") : L("Play the video: \(link.displayName)")
    }
}

/// A slight dim while pressed.
private struct ThumbnailButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
