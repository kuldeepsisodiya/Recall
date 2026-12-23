import AVFAudio
import Foundation

/// Converts microphone audio to text. Engines are interchangeable.
public protocol TranscriptionEngine: Sendable {
    var id: String { get }
    func supports(_ language: SpeechLanguage) async -> Bool
    /// Downloads the system assets the language needs, if any.
    func prepare(_ language: SpeechLanguage) async throws
    func transcribe(
        _ audio: AsyncStream<AudioChunk>, language: SpeechLanguage, vocabulary: [String]
    ) async throws -> AsyncThrowingStream<Transcript, any Error>
}

/// Converts one sentence of text to audio. Engines are interchangeable.
public protocol VoiceEngine: Sendable {
    var id: String { get }
    var displayName: String { get }
    func isReady() async -> Bool
    func synthesize(_ sentence: String, language: SpeechLanguage) async throws -> AudioChunk
}

public enum SpeechLanguage: String, CaseIterable, Sendable, Codable {
    case english, hindi, hinglish
}

public struct Transcript: Sendable, Equatable {
    public var text: String
    /// Provisional text may still change; a final result replaces it.
    public var isFinal: Bool

    public init(text: String, isFinal: Bool) {
        self.text = text
        self.isFinal = isFinal
    }
}

/// Mono float samples, safe to pass between actors.
public struct AudioChunk: Sendable, Equatable {
    public var samples: [Float]
    public var sampleRate: Double

    public init(samples: [Float], sampleRate: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
    }

    public var duration: TimeInterval { sampleRate > 0 ? Double(samples.count) / sampleRate : 0 }

    /// Averages the channels of a float buffer, or takes only the first.
    public init?(_ buffer: AVAudioPCMBuffer, firstChannelOnly: Bool = false) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return nil }
        let frames = Int(buffer.frameLength)
        let count = firstChannelOnly ? 1 : Int(buffer.format.channelCount)
        let stride = buffer.stride
        var mixed = [Float](repeating: 0, count: frames)
        for channel in 0..<count {
            let source = buffer.format.isInterleaved ? channels[0] + channel : channels[channel]
            for frame in 0..<frames { mixed[frame] += source[frame * stride] }
        }
        if count > 1 { for frame in 0..<frames { mixed[frame] /= Float(count) } }
        self.init(samples: mixed, sampleRate: buffer.format.sampleRate)
    }

    public func makeBuffer() -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let destination = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { destination.update(from: base, count: samples.count) }
        }
        return buffer
    }
}

public enum SpeechError: LocalizedError, Sendable, Equatable {
    case languageUnavailable(SpeechLanguage)
    case voiceUnavailable
    case synthesisFailed
    case audioFormat
    case microphoneDenied
    case noInputDevice

    public var errorDescription: String? {
        switch self {
        case .languageUnavailable(let language): "Speech recognition for \(language.rawValue) isn’t available on this Mac."
        case .voiceUnavailable: "No voice is installed for this language."
        case .synthesisFailed: "The voice couldn’t read this sentence."
        case .audioFormat: "This audio format isn’t supported."
        case .microphoneDenied: "Recall needs microphone access. You can allow it in System Settings."
        case .noInputDevice: "No microphone is connected."
        }
    }
}
