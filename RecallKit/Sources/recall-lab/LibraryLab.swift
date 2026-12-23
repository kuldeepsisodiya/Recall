import Foundation
import RecallLibrary

enum LibraryLab {
    /// recall-lab search <pdf> <question...>
    static func run(pdf: String, questions: [String]) async throws {
        let index = try LibraryIndex(url: URL(filePath: "lab-output/index.sqlite"))
        let clock = ContinuousClock()
        var start = clock.now
        let summary = try await index.add(URL(filePath: pdf))
        print("indexed in \(clock.now - start): \(summary.pages) pages, \(summary.passages) passages, \(summary.pagesWithoutText.count) without text")
        for question in questions {
            start = clock.now
            let hits = try await index.search(question)
            print("\n# \(question)  (\(clock.now - start))")
            for hit in hits { print("  pdf \(hit.pageIndex + 1) printed \(hit.displayPage): \(hit.text.prefix(110))") }
        }
    }

    /// recall-lab eval <pdf> <tsv>: each line is "acceptable PDF pages<TAB>question". Runs only on this Mac.
    static func evaluate(pdf: String, questions: String) async throws {
        let index = try LibraryIndex(url: nil)
        try await index.add(URL(filePath: pdf))
        var first = 0, topFive = 0, total = 0
        for line in try String(contentsOfFile: questions, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let expected = Set(parts[0].split(separator: ",").compactMap { Int($0) })
            let pages = try await index.search(String(parts[1])).map { $0.pageIndex + 1 }
            total += 1
            if let page = pages.first, expected.contains(page) { first += 1 }
            if pages.contains(where: expected.contains) { topFive += 1 } else {
                print("missed:", parts[1], "| wanted", parts[0], "| got", pages)
            }
        }
        print("first result right: \(first)/\(total), in top five: \(topFive)/\(total)")
    }

    /// recall-lab heard <pdf> <tsv>: each line is "book term, or -<TAB>what the recogniser wrote". Runs only on this Mac.
    static func heard(pdf: String, lines: String) async throws {
        let index = try LibraryIndex(url: nil)
        try await index.add(URL(filePath: pdf))
        var found = 0, wanted = 0, extra = 0, clean = 0
        for line in try String(contentsOfFile: lines, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let matches = try await index.spokenHints(for: parts[1]).soundalikes
            let isRight = matches.contains { $0.terms.contains(parts[0]) }
            if parts[0] == "-" { clean += 1; extra += matches.isEmpty ? 0 : 1 } else { wanted += 1; found += isRight ? 1 : 0 }
            if parts[0] != "-" || !matches.isEmpty {
                print(parts[0] == "-" ? "extra" : isRight ? "found" : "MISSED", parts[0], "|", parts[1], "|",
                      matches.map { "\($0.heard)→\($0.terms.joined(separator: "/"))" }.joined(separator: ", "))
            }
        }
        print("misheard terms found: \(found)/\(wanted), clean questions with a needless suggestion: \(extra)/\(clean)")
    }
}
