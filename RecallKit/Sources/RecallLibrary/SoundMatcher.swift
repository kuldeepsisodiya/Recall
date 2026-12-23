import Foundation

/// Something the microphone heard that isn't in the student's books, and the book terms it sounds like.
public struct Soundalike: Sendable, Equatable {
    public var heard: String
    public var terms: [String]

    public init(heard: String, terms: [String]) { self.heard = heard; self.terms = terms }
}

/// What the tutor needs to make sense of a question that came through the microphone.
public struct SpokenHints: Sendable, Equatable {
    public var soundalikes: [Soundalike]
    /// The words the student's books use most, for mistakes that no longer sound alike.
    public var bookTerms: [String]

    public init(soundalikes: [Soundalike] = [], bookTerms: [String] = []) {
        self.soundalikes = soundalikes
        self.bookTerms = bookTerms
    }
}

/// Finds book terms behind misheard words: "graduation" for cavitation, "but flowy" for butterfly.
/// It only suggests. The tutor decides whether a suggestion fits the sentence.
struct SoundMatcher: Sendable {
    static let threshold = 0.66
    /// Romanised Hindi and everyday English that must never be taken for a misheard term.
    private static let everyday: Set<String> = Set("""
        kaam karta karti karte karne karo jate jata jati jaye jaaye jao gaya gayi gaye pehle baad kaise kaisa kaisi kaunsa kaunsi \
        andar bahar upar neeche niche saath pakadta banate banata banana banta bante leta lete deta dete dega denge lagta lagate \
        jagah hone hoga hogi honge kyun kyon aata aati aate wahan yahan jahan jaise waise lekin magar agar kyunki isliye taki \
        farak pharak phark taraf matlab samajh samjhao samjhaiye bataiye bataye batana chahiye sakta sakte sakti rokte rokna \
        phat phir abhi sirf bahut thoda jyada zyada accha theek sahi galat naam cheez cheezon tarah tarika wala waale \
        because before after between therefore however whenever cannot follow follows compare remains matter series second \
        should question answer another example different number little people really something through without where which \
        minute control during rather itself either always already within itself around better
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private let known: Set<String>
    private let common: [String]
    /// `weight` favours words the books use often; they're likelier to be asked about.
    private let terms: [(word: String, sound: [Character], weight: Double)]

    init(texts: [String]) {
        var counts: [String: Int] = [:]
        for text in texts { for word in Self.words(text) { counts[word, default: 0] += 1 } }
        known = Set(counts.keys.map(Self.stem))
        // Rare or short words are too often noise from tables and formulas.
        var best: [String: (word: String, count: Int)] = [:]
        for (word, count) in counts where count > 1 && word.count >= 6 && !Self.everyday.contains(word) {
            let stem = Self.stem(word)
            let current = best[stem]
            let isBetter = current.map { count > $0.count || (count == $0.count && word < $0.word) } ?? true
            best[stem] = (isBetter ? word : current!.word, count + (current?.count ?? 0))
        }
        common = best.values.filter { $0.word.count >= 6 }.sorted { $0.count == $1.count ? $0.word < $1.word : $0.count > $1.count }.prefix(80).map(\.word)
        terms = best.values.sorted { $0.word < $1.word }.map { ($0.word, Self.sound($0.word), min(0.03 * log2(Double($0.count)), 0.15)) }
    }

    func hints(for question: String) -> SpokenHints {
        SpokenHints(soundalikes: matches(in: question), bookTerms: common)
    }

    func matches(in question: String) -> [Soundalike] {
        let words = Self.words(question)
        let asked = Set(words.map(Self.stem))
        let unknown = words.map { $0.count >= 4 && !known.contains(Self.stem($0)) && !QueryTerms.isIgnored($0) && !Self.everyday.contains($0) }
        var found: [(range: Range<Int>, score: Double, match: Soundalike)] = []
        for length in 1...2 {
            for start in words.indices where start + length <= words.count {
                let range = start..<(start + length)
                // A pair is one long word the recogniser split, so one half must be unknown.
                guard range.contains(where: { unknown[$0] }) else { continue }
                let heard = words[range].joined()
                guard length == 1 || (heard.count >= 7 && !words[range].contains { QueryTerms.isIgnored($0) || Self.everyday.contains($0) }) else { continue }
                let best = ranked(heard).filter { !asked.contains(Self.stem($0.word)) }.prefix(3)
                guard let top = best.first else { continue }
                found.append((range, top.score, Soundalike(heard: words[range].joined(separator: " "),
                                                           terms: best.filter { $0.score > top.score - 0.1 }.map(\.word))))
            }
        }
        var taken: [(range: Range<Int>, match: Soundalike)] = []
        for item in found.sorted(by: { $0.score > $1.score }) where !taken.contains(where: { $0.range.overlaps(item.range) }) {
            taken.append((item.range, item.match))
        }
        return taken.sorted { $0.range.lowerBound < $1.range.lowerBound }.prefix(3).map(\.match)
    }

    func ranked(_ heard: String) -> [(word: String, score: Double)] {
        let sound = Self.sound(heard)
        guard sound.count >= 3 else { return [] }
        return terms.compactMap { term in
            guard abs(term.sound.count - sound.count) <= max(3, sound.count / 2) else { return nil }
            let similarity = Self.similarity(sound, term.sound)
            // Recognisers often drop the end of an unfamiliar word: "flap" for flapper.
            let isCut = heard.count >= 4 && term.word.hasPrefix(heard)
            guard isCut || similarity >= Self.threshold else { return nil }
            return (term.word, (isCut ? max(similarity, 0.75) : similarity) + term.weight)
        }.sorted { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init)
    }

    static func stem(_ word: String) -> String {
        for ending in ["ing", "ed", "es", "s"] where word.count > ending.count + 3 && word.hasSuffix(ending) {
            return String(word.dropLast(ending.count))
        }
        return word
    }

    /// Rough pronunciation: one letter per sound, without silent or doubled letters.
    static func sound(_ word: String) -> [Character] {
        var text = word
        for (spelling, sound) in [("tion", "Sn"), ("sion", "Sn"), ("ph", "f"), ("ght", "t"), ("ck", "k"), ("sh", "S"), ("ch", "C"),
                                  ("qu", "kv"), ("x", "ks"), ("ce", "se"), ("ci", "si"), ("cy", "si"), ("c", "k"), ("q", "k"),
                                  ("z", "s"), ("w", "v"), ("y", "i"), ("ee", "i"), ("ea", "i"), ("oo", "u")] {
            text = text.replacing(spelling, with: sound)
        }
        return text.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    private static let vowels = Set<Character>("aeiou")
    private static let groups: [Set<Character>] = ["pbfv", "td", "kg", "sSCj", "mn", "lr"].map { Set($0) }

    /// 1 for the same sound, 0 for nothing in common. Vowels and related consonants are cheap to confuse.
    static func similarity(_ a: [Character], _ b: [Character]) -> Double {
        func swap(_ x: Character, _ y: Character) -> Double {
            if x == y { return 0 }
            if vowels.contains(x), vowels.contains(y) { return 0.4 }
            return groups.contains { $0.contains(x) && $0.contains(y) } ? 0.5 : 1
        }
        func drop(_ x: Character) -> Double { vowels.contains(x) || x == "r" || x == "h" ? 0.5 : 1 }
        var previous = b.reduce(into: [0.0]) { $0.append($0.last! + drop($1)) }
        for x in a {
            var row = [previous[0] + drop(x)]
            for (j, y) in b.enumerated() {
                row.append(min(previous[j] + swap(x, y), previous[j + 1] + drop(x), row[j] + drop(y)))
            }
            previous = row
        }
        return 1 - previous[b.count] / Double(max(a.count, b.count))
    }
}
