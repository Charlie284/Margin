import SwiftUI

extension EnvironmentValues {
  @Entry var workspaceWikiLink: (String) -> URL? = { _ in nil }
}

struct InlineMarkdownText: View {
  let source: String
  var font: Font
  var color: Color = .primary
  var accent: Color = .accentColor
  var baseURL: URL?
  @Environment(\.workspaceWikiLink) private var workspaceWikiLink

  var body: some View {
    Text(Self.attributedMarkdown(source, baseURL: baseURL, wikiLink: workspaceWikiLink))
      .font(font)
      .foregroundStyle(color)
      .tint(accent)
  }

  static func attributedMarkdown(
    _ source: String, baseURL: URL?, wikiLink: (String) -> URL?
  ) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace,
      failurePolicy: .returnPartiallyParsedIfPossible
    )

    var result = (try? AttributedString(markdown: source, options: options, baseURL: baseURL))
      ?? AttributedString(source)

    guard source.contains("[["), let expression = try? NSRegularExpression(
      pattern: #"\[\[([^\[\]\r\n]+)\]\]"#
    ) else { return result }
    let text = String(result.characters)
    let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
    for match in matches.reversed() {
      guard let content = Range(match.range(at: 1), in: text),
        let matched = Range(match.range, in: text)
      else { continue }
      let parts = text[content].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
      guard let destination = parts.first, let url = wikiLink(String(destination)) else { continue }
      let lower = result.characters.index(
        result.startIndex, offsetBy: text.distance(from: text.startIndex, to: matched.lowerBound)
      )
      let upper = result.characters.index(
        lower, offsetBy: text.distance(from: matched.lowerBound, to: matched.upperBound)
      )
      let runs = result[lower..<upper].runs
      guard !runs.contains(where: {
        $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true
      }) else { continue }

      let label = (parts.last ?? destination).trimmingCharacters(in: .whitespaces)
      var link = AttributedString(
        label.isEmpty ? String(destination) : label, attributes: runs.first?.attributes ?? .init()
      )
      link.link = url
      result.replaceSubrange(lower..<upper, with: link)
    }
    return result
  }
}
