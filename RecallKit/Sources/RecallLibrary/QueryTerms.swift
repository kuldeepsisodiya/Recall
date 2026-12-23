import Foundation
import RecallCore

/// Picks the search words out of a spoken question in English or Hinglish.
public enum QueryTerms {
    private static let ignored: Set<String> = Set("""
        a an the is are was were be been of in on at to for from by with and or not it its this that these those what which who \
        why how when where does do did can could should would will shall may might me my i you your we us our they their explain \
        define describe tell give example examples please about between difference mean meaning means briefly detail \
        kya hai hain hota hoti hote ka ki ke ko se mein me par aur ya kaise kyu kyun kab kahan kaun matlab samjhao samjha \
        batao bata do karo kar karna karte karta hum mujhe mera isko iska iske yeh ye woh wo toh to bhi nahi nahin ek \
        dono fark antar dekho accha phir kitna kitni kitne liye wala wali hona chahiye tha thi the raha rahi
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func isIgnored(_ word: String) -> Bool { ignored.contains(word) }

    public static func extract(from question: String) -> [String] {
        var seen = Set<String>()
        return question.lowercased()
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
            .filter { $0.count > 1 && !ignored.contains($0) && seen.insert($0).inserted }
            .prefix(16).map { $0 }
    }
}

/// Re-orders keyword matches: passages that cover more of the question, keep its phrases
/// together, and aren't index or contents pages come first.
enum PassageRanker {
    static func rank(_ candidates: [SourcePassage], terms: [String]) -> [SourcePassage] {
        let scored = candidates.enumerated().map { position, passage in
            (score: score(passage.text, terms: terms, position: position), position: position, passage: passage)
        }
        return scored
            .sorted { $0.score == $1.score ? $0.position < $1.position : $0.score > $1.score }
            .map(\.passage)
    }

    private static func score(_ original: String, terms: [String], position: Int) -> Double {
        let text = original.lowercased()
        let covered = terms.count { text.contains(stem($0)) }
        let pairs = zip(terms, terms.dropFirst()).map { "\($0) \($1)" }
        let kept = pairs.count { text.contains($0) }
        var score = 1 / Double(position + 2)
        score += 2 * Double(covered) / Double(max(terms.count, 1))
        score += 1.5 * Double(kept) / Double(max(pairs.count, 1))
        if isListing(original) { score -= 2.5 }
        return score
    }

    private static func stem(_ term: String) -> String {
        term.count > 5 ? String(term.prefix(term.count - 2)) : term
    }

    /// Contents and index pages are mostly page numbers and match everything.
    static func isListing(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 30 else { return false }
        let numbers = words.filter { $0.contains(where: \.isNumber) && $0.allSatisfy { $0.isNumber || ".,–-".contains($0) } }
        return Double(numbers.count) / Double(words.count) > 0.17 || text.contains(". . . .") || text.contains(".....")
    }
}
