import Foundation

/// Cuts a page into overlapping passages. A passage never crosses a page, so every
/// citation has exactly one page.
public enum PageChunker {
    public static func passages(from page: String, target: Int = 900, overlap: Int = 150) -> [String] {
        let text = normalize(page)
        guard text.count > 40 else { return [] }
        guard text.count > target + overlap else { return [text] }
        var passages: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let limit = text.index(start, offsetBy: target, limitedBy: text.endIndex) ?? text.endIndex
            var end = limit
            if limit < text.endIndex {
                let window = text.index(limit, offsetBy: -target / 4)..<limit
                let boundary = text.range(of: ". ", options: .backwards, range: window)
                    ?? text.range(of: " ", options: .backwards, range: window)
                if let boundary { end = boundary.upperBound }
            }
            passages.append(text[start..<end].trimmingCharacters(in: .whitespaces))
            if end == text.endIndex { break }
            let back = text.index(end, offsetBy: -overlap)
            start = text.range(of: " ", range: back..<end)?.upperBound ?? end
        }
        return passages
    }

    /// Joins hyphenated line breaks and collapses whitespace.
    static func normalize(_ page: String) -> String {
        page.replacing(/(\p{L})-\s*\n\s*(\p{Ll})/) { "\($0.1)\($0.2)" }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
