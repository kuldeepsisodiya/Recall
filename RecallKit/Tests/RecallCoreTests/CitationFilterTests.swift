import Testing
@testable import RecallCore

@Suite struct CitationFilterTests {
    private func run(_ pieces: [String], sources: Int = 3) -> CitationFilter.Output {
        var filter = CitationFilter(sourceCount: sources)
        var total = CitationFilter.Output()
        for output in pieces.map({ filter.append($0) }) + [filter.finish()] {
            total.text += output.text
            total.citations += output.citations
        }
        return total
    }

    @Test func markersSplitAcrossChunks() {
        let result = run(["Sample fast enough [", "S", "2] always."])
        #expect(result.text == "Sample fast enough  always.")
        #expect(result.citations == [2])
    }

    @Test func groupedMarkers() { #expect(run(["Yes [S1, S3]."]).citations == [1, 3]) }

    @Test func inventedSourcesAreDropped() {
        let result = run(["Claim [S9][S0]."])
        #expect(result.citations.isEmpty && result.text == "Claim .")
        #expect(run(["Claim [S1]."], sources: 0).citations.isEmpty)
    }

    @Test func ordinaryBracketsSurvive() { #expect(run(["x[n] and [Signal] and [0,1]"]).text == "x[n] and [Signal] and [0,1]") }
}
