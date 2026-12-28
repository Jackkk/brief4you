import SwiftUI

/// Shows simple Markdown: paragraphs, headings, bullet and numbered lists, and inline
/// styles (bold, italic, `code`, links). SwiftUI's Text only understands the inline part,
/// so the blocks are laid out here.
struct MarkdownText: View {
    private let blocks: [MarkdownBlock]

    init(_ markdown: String) {
        blocks = MarkdownBlock.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    Text(Self.inline(text))
                        .font(.subheadline.bold())
                case .paragraph(let text):
                    Text(Self.inline(text))
                case .listItem(let marker, let text, let level):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(marker)
                            .monospacedDigit()
                        Text(Self.inline(text))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(level) * 16)
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .textSelection(.enabled)
    }

    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

nonisolated enum MarkdownBlock: Equatable {
    case heading(String)
    case paragraph(String)
    case listItem(marker: String, text: String, level: Int)

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
        }

        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let indent = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.isEmpty {
                flushParagraph()
            } else if let heading = headingText(line) {
                flushParagraph()
                blocks.append(.heading(heading))
            } else if let (marker, text) = listItem(line) {
                flushParagraph()
                blocks.append(.listItem(marker: marker, text: text, level: min(indent / 2, 3)))
            } else if case .listItem(let marker, let text, let level)? = blocks.last, paragraph.isEmpty, indent > 0 {
                // An indented line right after a list item continues that item.
                blocks[blocks.count - 1] = .listItem(marker: marker, text: text + " " + line, level: level)
            } else {
                paragraph.append(line)
            }
        }
        flushParagraph()
        return blocks
    }

    private static func headingText(_ line: String) -> String? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    private static func listItem(_ line: String) -> (String, String)? {
        for bullet in ["- ", "* ", "+ ", "• "] where line.hasPrefix(bullet) {
            return ("•", String(line.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 3 {
            let rest = line.dropFirst(digits.count)
            if let delimiter = rest.first, delimiter == "." || delimiter == ")", rest.dropFirst().first == " " {
                return ("\(digits).", rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }
}
