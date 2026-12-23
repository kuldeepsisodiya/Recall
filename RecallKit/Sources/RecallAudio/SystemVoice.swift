import AVFAudio
import Foundation

/// Apple's built-in voices. Always available, so it's the fallback.
public struct SystemVoice: VoiceEngine {
    public let id = "system"
    public let displayName = "Mac Voice"

    public init() {}

    public func isReady() async -> Bool { !AVSpeechSynthesisVoice.speechVoices().isEmpty }

    static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) }
            .max { ($0.quality.rawValue, $0.language == "en-IN" ? 1 : 0) < ($1.quality.rawValue, $1.language == "en-IN" ? 1 : 0) }
    }

    public func synthesize(_ sentence: String, language: SpeechLanguage) async throws -> AudioChunk {
        let hasDevanagari = sentence.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        guard let voice = Self.bestVoice(for: hasDevanagari ? "hi" : "en") else { throw SpeechError.voiceUnavailable }
        return try await SystemVoiceRenderer().render(SpeakableText.prepare(sentence), voice: voice)
    }
}

@MainActor
private final class SystemVoiceRenderer {
    private let synthesizer = AVSpeechSynthesizer()

    nonisolated init() {}

    func render(_ text: String, voice: AVSpeechSynthesisVoice) async throws -> AudioChunk {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        synthesizer.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return continuation.finish() }
            if let chunk = AudioChunk(pcm) { continuation.yield(chunk) }
        }
        var result: AudioChunk?
        for await chunk in stream {
            if result == nil { result = chunk } else { result?.samples += chunk.samples }
        }
        guard let result else { throw SpeechError.synthesisFailed }
        return result
    }
}
