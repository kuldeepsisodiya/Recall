import Foundation

/// Turns streamed text into speakable sentences as early as possible.
/// Handles the Devanagari danda, and avoids splitting decimals and common abbreviations.
public struct SentenceSplitter: Sendable {
    private var buffer = ""
    private static let abbreviations: Set<String> = [
        "e.g", "i.e", "fig", "eq", "dr", "prof", "mr", "mrs", "vs", "etc", "no", "approx", "ch", "sec", "vol", "ed",
    ]

    public init() {}

    public mutating func append(_ text: String) -> [String] {
        buffer += text
        var sentences: [String] = []
        while let end = nextBoundary() {
            let sentence = buffer[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[end...])
            if !sentence.isEmpty { sentences.append(sentence) }
        }
        return sentences
    }

    /// Returns whatever is left once the stream ends.
    public mutating func finish() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private func nextBoundary() -> String.Index? {
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let character = buffer[index]
            let next = buffer.index(after: index)
            switch character {
            case "\n", "।", "॥":
                return next
            case ".", "!", "?":
                // The following character must have arrived before we can decide.
                guard next < buffer.endIndex else { return nil }
                if buffer[next].isWhitespace, character != "." || !endsWithAbbreviation(before: index) {
                    return next
                }
            default:
                break
            }
            index = next
        }
        return nil
    }

    private func endsWithAbbreviation(before index: String.Index) -> Bool {
        let word = buffer[..<index].split(whereSeparator: { $0.isWhitespace || $0 == "(" }).last ?? ""
        if Self.abbreviations.contains(word.lowercased()) { return true }
        // Initials ("B. P. Lathi") and list numbers ("1. Sampling").
        if word.count == 1, let only = word.first, only.isUppercase { return true }
        return word.count <= 2 && !word.isEmpty && word.allSatisfy(\.isNumber)
            && word.startIndex == buffer.firstIndex(where: { !$0.isWhitespace })
    }
}
