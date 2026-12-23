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
}
