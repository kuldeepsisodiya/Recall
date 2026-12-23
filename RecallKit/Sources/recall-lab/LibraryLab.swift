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
}
