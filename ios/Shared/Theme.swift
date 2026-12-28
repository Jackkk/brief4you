import SwiftUI

/// Canonical Brief4you DESIGN.md v3.0 tokens (Violet, Light Grey & White — matches design-tokens.json & web styles.css).
nonisolated enum Theme {
    static let text = Color(hex: 0x111318)
    static let textSecondary = Color(hex: 0x3F4451)
    static let background = Color(hex: 0xF6F7F9)
    static let surface = Color.white
    static let subtle = Color(hex: 0xEFEFF4)
    static let accent = Color(hex: 0x5722B8)
    static let accentHover = Color(hex: 0x461999)
    static let accentInk = Color(hex: 0x3B1385)
    static let accentSoft = Color(hex: 0xF3EEFF)
    static let violet = Color(hex: 0x5722B8)
    static let violetBackground = Color(hex: 0xF3EEFF)
    static let violetBorder = Color(hex: 0xDDD6FE)
    static let podcastPlayingBackground = Color(hex: 0xF7F4FF)
    static let podcastPlayingBorder = Color(hex: 0xC4B5FD)
    static let danger = Color(hex: 0xCF222E)
    static let border = Color(hex: 0xE4E6EC)
    static let muted = Color(hex: 0x646B7A)
    static let success = Color(hex: 0x15803D)
    static let successBackground = Color(hex: 0xDCFCE7)
    static let dangerBackground = Color(hex: 0xFFEBE9)
    static let badgeBackground = Color(hex: 0xEFEFF4)
    static let noticeBackground = Color(hex: 0xF3EEFF)
    static let noticeBorder = Color(hex: 0xC4B5FD)
    static let highlight = Color(hex: 0xFEF3C7)
    static let attention = Color(hex: 0x9A6700)
    static let attentionBackground = Color(hex: 0xFEF3C7)
    static let unreadBadge = Color(hex: 0xE11D48)
}

extension Color {
    nonisolated init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// White box with a thin border and rounded corners (`.card` on the web).
struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

/// The web app's buttons: primary (blue), secondary (white) and danger (red text).
struct WebButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }

    var kind: Kind = .primary
    var small = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(small ? .subheadline : .body)
            .padding(.horizontal, small ? 10 : 14)
            .padding(.vertical, small ? 4 : 8)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(kind == .primary ? Theme.accent : Theme.border))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.6)
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary: Theme.text
        case .danger: Theme.danger
        }
    }

    private var background: Color {
        kind == .primary ? Theme.accent : .white
    }
}

extension ButtonStyle where Self == WebButtonStyle {
    static var primary: WebButtonStyle { WebButtonStyle(kind: .primary) }
    static var secondary: WebButtonStyle { WebButtonStyle(kind: .secondary) }
    static var danger: WebButtonStyle { WebButtonStyle(kind: .danger) }
    static func web(_ kind: WebButtonStyle.Kind, small: Bool) -> WebButtonStyle { WebButtonStyle(kind: kind, small: small) }
}

/// Small rounded label, e.g. "AI analysis" (green) or "Analysis failed" (red).
struct Badge: View {
    enum Kind { case neutral, success, danger, attention }

    let text: String
    var kind: Kind = .neutral

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .foregroundStyle(colors.text)
            .background(colors.fill, in: Capsule())
    }

    private var colors: (text: Color, fill: Color) {
        switch kind {
        case .neutral: (Theme.muted, Theme.badgeBackground)
        case .success: (Theme.success, Theme.successBackground)
        case .danger: (Theme.danger, Theme.dangerBackground)
        case .attention: (Theme.attention, Theme.attentionBackground)
        }
    }
}

/// Light blue information box (`.notice` on the web).
struct NoticeView: View {
    let text: String

    var body: some View {
        Text(text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.noticeBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.noticeBorder))
    }
}

extension View {
    /// Text field with the web app's thin border.
    func webField() -> some View {
        self
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }
}
