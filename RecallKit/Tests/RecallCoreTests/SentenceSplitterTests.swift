import Testing
@testable import RecallCore

@Suite struct SentenceSplitterTests {
    private func split(_ pieces: [String]) -> [String] {
        var splitter = SentenceSplitter()
        var out = pieces.flatMap { splitter.append($0) }
        if let rest = splitter.finish() { out.append(rest) }
        return out
    }

    @Test func splitsAcrossChunks() {
        #expect(split(["PCM has three st", "eps. First is samp", "ling."]) == ["PCM has three steps.", "First is sampling."])
    }

    @Test func splitsDevanagari() {
        #expect(split(["नमूना लेना पहला चरण है। फिर क्वांटाइज़ेशन होता है।"]) == ["नमूना लेना पहला चरण है।", "फिर क्वांटाइज़ेशन होता है।"])
    }

    @Test func keepsDecimalsAndAbbreviations() {
        #expect(split(["Use 3.5 V, e.g. from B. P. Lathi. Next one."]) == ["Use 3.5 V, e.g. from B. P. Lathi.", "Next one."])
    }

    @Test func keepsListNumbersAttached() {
        #expect(split(["1. Sampling is first. 2. Then quantise."]) == ["1. Sampling is first.", "2. Then quantise."])
    }

    @Test func waitsForCharacterAfterPeriod() {
        var splitter = SentenceSplitter()
        #expect(splitter.append("The value is 3.").isEmpty)
        #expect(splitter.append("5 volts. ") == ["The value is 3.5 volts."])
    }
}
