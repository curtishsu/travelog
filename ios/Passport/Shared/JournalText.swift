import SwiftUI

/// Journal text with headings, lists and line breaks, the same parts of Markdown the web app shows.
struct JournalText: View {
    private struct Line: Identifiable {
        let id: Int
        var heading = 0
        var marker: String?
        let text: String
    }

    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                if let marker = line.marker {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(marker).foregroundStyle(.secondary)
                        Text(line.text)
                    }
                    .accessibilityElement(children: .combine)
                } else if line.heading > 0 {
                    Text(line.text)
                        .font(line.heading == 1 ? .title2.bold() : line.heading == 2 ? .title3.bold() : .headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 4)
                } else {
                    Text(line.text)
                }
            }
        }
    }

    private var lines: [Line] {
        text.components(separatedBy: .newlines).enumerated().map { index, line in
            if let match = line.firstMatch(of: /^\s{0,3}(#{1,6})\s+(.*)$/) {
                return Line(id: index, heading: match.1.count, text: Self.plain(match.2))
            }
            if let match = line.firstMatch(of: /^\s*[-*+]\s+(.*)$/) {
                return Line(id: index, marker: "•", text: Self.plain(match.1))
            }
            if let match = line.firstMatch(of: /^\s*(\d{1,9}[.)])\s+(.*)$/) {
                return Line(id: index, marker: String(match.1), text: Self.plain(match.2))
            }
            return Line(id: index, text: Self.plain(line[...]))
        }
    }

    /// Without markers such as ** around words.
    private static func plain(_ text: Substring) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard text.contains(where: { "*_`[\\~".contains($0) }),
              let parsed = try? AttributedString(markdown: String(text), options: options) else { return String(text) }
        return String(parsed.characters)
    }
}
