import AVFAudio
import Foundation
import Speech

/// On-device transcription with Apple's SpeechAnalyzer.
public struct AppleTranscriptionEngine: TranscriptionEngine {
    public let id = "apple-speech"

    public init() {}

    /// Locales in order of preference. Which exist depends on the macOS version, so check at runtime.
    static func candidates(for language: SpeechLanguage) -> [String] {
        switch language {
        case .english: ["en_IN", "en_US"]
        case .hindi: ["hi_IN"]
        case .hinglish: ["mul_IN", "hi_IN", "en_IN"]
        }
    }

    public static func locale(for language: SpeechLanguage) async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        let supported = await SpeechTranscriber.supportedLocales
        for candidate in candidates(for: language) {
            if let match = supported.first(where: { $0.identifier == candidate }) { return match }
        }
        return nil
    }

    public func supports(_ language: SpeechLanguage) async -> Bool {
        await Self.locale(for: language) != nil
    }

    public func prepare(_ language: SpeechLanguage) async throws {
        guard let locale = await Self.locale(for: language) else { throw SpeechError.languageUnavailable(language) }
        try await Self.install(for: SpeechTranscriber(locale: locale, preset: .progressiveTranscription))
    }

    static func install(for transcriber: SpeechTranscriber) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    public func transcribe(
        _ audio: AsyncStream<AudioChunk>, language: SpeechLanguage, vocabulary: [String]
    ) async throws -> AsyncThrowingStream<Transcript, any Error> {
        guard let locale = await Self.locale(for: language) else { throw SpeechError.languageUnavailable(language) }
        return try await transcribe(audio, locale: locale, vocabulary: vocabulary)
    }

    public func transcribe(
        _ audio: AsyncStream<AudioChunk>, locale: Locale, vocabulary: [String]
    ) async throws -> AsyncThrowingStream<Transcript, any Error> {
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        try await Self.install(for: transcriber)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechError.audioFormat
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try await analyzer.setContext(context)
        }
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: inputs)

        let feeder = Task {
            var converter: BufferConverter?
            for await chunk in audio {
                if converter?.inputRate != chunk.sampleRate { converter = BufferConverter(from: chunk.sampleRate, to: format) }
                if let buffer = converter?.convert(chunk) { feed.yield(AnalyzerInput(buffer: buffer)) }
            }
            feed.finish()
            if Task.isCancelled { await analyzer.cancelAndFinishNow() } else {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            }
        }

        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    for try await result in transcriber.results {
                        continuation.yield(Transcript(text: String(result.text.characters), isFinal: result.isFinal))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { reason in
                guard case .cancelled = reason else { return }
                feeder.cancel()
                reader.cancel()
                Task { await analyzer.cancelAndFinishNow() }
            }
        }
    }
}

/// Resamples a continuous stream of chunks, keeping filter state between them.
final class BufferConverter {
    let inputRate: Double
    private let converter: AVAudioConverter
    private let output: AVAudioFormat

    init?(from rate: Double, to output: AVAudioFormat) {
        guard let input = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.primeMethod = .none
        inputRate = rate
        self.converter = converter
        self.output = output
    }

    func convert(_ chunk: AudioChunk) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount(chunk.duration * output.sampleRate) + 64
        guard let source = chunk.makeBuffer(),
              let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        // The converter calls this block synchronously, on this thread.
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = source
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        return error == nil && result.frameLength > 0 ? result : nil
    }
}
