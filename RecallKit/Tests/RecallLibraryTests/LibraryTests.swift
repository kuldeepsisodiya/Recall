import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import RecallLibrary

@Suite struct LibraryTests {
    @Test func chunksStayWithinTargetAndKeepAllText() {
        let page = (1...80).map { "Sentence number \($0) explains sampling." }.joined(separator: " ")
        let passages = PageChunker.passages(from: page)
        #expect(passages.count > 2)
        #expect(passages.allSatisfy { $0.count <= 900 })
        for n in 1...80 { #expect(passages.contains { $0.contains("number \(n) ") }) }
    }

    @Test func findsBookTermsBehindMisheardWords() {
        let matcher = SoundMatcher(texts: Array(repeating: "Cavitation damages a butterfly valve. The flapper moves near the nozzle.", count: 3))
        #expect(matcher.matches(in: "kya vitation kya hota hai") == [Soundalike(heard: "vitation", terms: ["cavitation"])])
        #expect(matcher.matches(in: "What is a flap nozzle?").first?.terms == ["flapper"])
        #expect(matcher.matches(in: "butterflowery valve kaise kaam karta hai").map(\.terms) == [["butterfly"]])
        #expect(matcher.matches(in: "Cavitation ko kaise rokte hain?").isEmpty)
    }

    @Test func repairsHyphenation() { #expect(PageChunker.normalize("quanti-\nzation noise") == "quantization noise") }

    @Test func hinglishQuestionKeepsOnlyTechnicalTerms() {
        #expect(QueryTerms.extract(from: "Nyquist rate kya hota hai aur aliasing kab hoti hai?") == ["nyquist", "rate", "aliasing"])
    }

    @Test func indexesAndFindsTheRightPage() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try makePDF(at: url, pages: [
            "Aliasing occurs when a signal is sampled below the Nyquist rate and spectra overlap.",
            "Delta modulation suffers from slope overload when the step size is too small.", "",
        ])
        let index = try LibraryIndex(url: nil)
        let summary = try await index.add(url)
        #expect(summary.pages == 3 && summary.pagesWithoutText == [2])
        #expect(try await index.search("slope overload kab hota hai").first?.pageIndex == 1)
        #expect(try await index.search("\" OR * NEAR(").isEmpty)
        #expect(try await index.add(url).alreadyIndexed)
        let document = try #require(try await index.documents().first)
        #expect(document.pageCount == 3 && document.searchablePages == 2)
        try await index.remove(document.id)
        #expect(try await index.documents().isEmpty)
        #expect(try await index.search("slope overload").isEmpty)
    }

    private func makePDF(at url: URL, pages: [String]) throws {
        var box = CGRect(x: 0, y: 0, width: 900, height: 400)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for text in pages {
            context.beginPDFPage(nil)
            let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
            context.textPosition = CGPoint(x: 20, y: 200)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
    }
}
