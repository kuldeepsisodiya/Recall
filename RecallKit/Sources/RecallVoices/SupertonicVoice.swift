import CRecallONNX
import Foundation
import RecallAudio
import RecallCore

/// Neural voice that reads Devanagari Hindi, English and a mix of both, fully on device.
///
/// Inference steps follow Supertone's MIT-licensed sample. The model itself is OpenRAIL-M.
public actor SupertonicVoice: VoiceEngine {
    public nonisolated let id = "supertonic-3"
    public nonisolated let displayName = "Recall Voice"
    public static let voices = ["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"]

    private let folder: URL
    private let voice: String
    private let steps: Int
    private let speed: Float
    private var model: SupertonicModel?

    /// - Parameter steps: Denoising steps. Fewer is faster, more is clearer.
    public init(folder: URL, voice: String = "F1", steps: Int = 6, speed: Float = 1.05) {
        self.folder = folder
        self.voice = Self.voices.contains(voice) ? voice : "F1"
        self.steps = min(max(steps, 2), 16)
        self.speed = speed
    }

    public func isReady() -> Bool {
        SupertonicModel.requiredFiles(voice: voice).allSatisfy {
            FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
        }
    }

    /// Call when the app is quitting; exiting with a model open or loading crashes ONNX Runtime.
    public static func shutDown() { recall_onnx_shutdown() }

    /// Loads the model ahead of the first sentence.
    public func warmUp() throws { _ = try loaded() }

    public func synthesize(_ sentence: String, language: SpeechLanguage) throws -> AudioChunk {
        let hasDevanagari = sentence.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        return try loaded().synthesize(sentence, language: hasDevanagari ? "hi" : "en", steps: steps, speed: speed)
    }

    private func loaded() throws -> SupertonicModel {
        if let model { return model }
        guard isReady() else { throw SpeechError.voiceUnavailable }
        let model = try SupertonicModel(folder: folder, voice: voice)
        self.model = model
        return model
    }
}

private final class SupertonicModel {
    private struct Config: Decodable {
        struct Autoencoder: Decodable { let sample_rate: Int; let base_chunk_size: Int }
        struct Latent: Decodable { let chunk_compress_factor: Int; let latent_dim: Int }
        let ae: Autoencoder
        let ttl: Latent
    }

    private struct Style: Decodable {
        struct Part: Decodable { let data: [[[Float]]]; let dims: [Int] }
        let style_ttl: Part
        let style_dp: Part
    }

    private let config: Config
    private let indexer: [Int64]
    private let duration, encoder, estimator, vocoder: ONNXModel
    private let textStyle, durationStyle: Tensor

    static func requiredFiles(voice: String) -> [String] {
        ["duration_predictor.onnx", "text_encoder.onnx", "vector_estimator.onnx", "vocoder.onnx", "tts.json", "unicode_indexer.json"]
            .map { "onnx/\($0)" } + ["voice_styles/\(voice).json"]
    }

    init(folder: URL, voice: String) throws {
        let onnx = folder.appending(path: "onnx")
        let decoder = JSONDecoder()
        config = try decoder.decode(Config.self, from: Data(contentsOf: onnx.appending(path: "tts.json")))
        indexer = try decoder.decode([Int64].self, from: Data(contentsOf: onnx.appending(path: "unicode_indexer.json")))
        // Performance cores only; leaves room for audio and the interface.
        duration = try ONNXModel(onnx.appending(path: "duration_predictor.onnx"), threads: 4)
        encoder = try ONNXModel(onnx.appending(path: "text_encoder.onnx"), threads: 4)
        estimator = try ONNXModel(onnx.appending(path: "vector_estimator.onnx"), threads: 4)
        vocoder = try ONNXModel(onnx.appending(path: "vocoder.onnx"), threads: 4)

        let style = try decoder.decode(Style.self, from: Data(contentsOf: folder.appending(path: "voice_styles/\(voice).json")))
        textStyle = Tensor(style.style_ttl.data.joined().flatMap { $0 }, style.style_ttl.dims)
        durationStyle = Tensor(style.style_dp.data.joined().flatMap { $0 }, style.style_dp.dims)
    }

    func synthesize(_ sentence: String, language: String, steps: Int, speed: Float) throws -> AudioChunk {
        let text = SpeakableText.prepare(sentence)
        guard !text.isEmpty else { throw SpeechError.synthesisFailed }
        let ids = "<\(language)>\(text)</\(language)>".unicodeScalars.map { scalar -> Int64 in
            Int(scalar.value) < indexer.count ? indexer[Int(scalar.value)] : -1
        }
        let textIDs = Tensor(ids, [1, ids.count])
        let textMask = Tensor([Float](repeating: 1, count: ids.count), [1, 1, ids.count])

        let seconds = try duration.run(["text_ids": textIDs, "style_dp": durationStyle, "text_mask": textMask], output: "duration").floats
        guard let raw = seconds.first, raw.isFinite, raw > 0, raw < 120 else { throw SpeechError.synthesisFailed }
        let sampleCount = Int(raw / speed * Float(config.ae.sample_rate))

        let embedding = try encoder.run(["text_ids": textIDs, "style_ttl": textStyle, "text_mask": textMask], output: "text_emb")
        let chunk = config.ae.base_chunk_size * config.ttl.chunk_compress_factor
        let length = max((sampleCount + chunk - 1) / chunk, 1)
        let channels = config.ttl.latent_dim * config.ttl.chunk_compress_factor
        let latentMask = Tensor([Float](repeating: 1, count: length), [1, 1, length])
        let total = Tensor([Float(steps)], [1])

        var latent = Self.noise(channels * length)
        for step in 0..<steps {
            latent = try estimator.run([
                "noisy_latent": Tensor(latent, [1, channels, length]), "text_emb": embedding, "style_ttl": textStyle,
                "latent_mask": latentMask, "text_mask": textMask, "current_step": Tensor([Float(step)], [1]), "total_step": total,
            ], output: "denoised_latent").floats
        }
        let wave = try vocoder.run(["latent": Tensor(latent, [1, channels, length])], output: "wav_tts").floats
        return AudioChunk(samples: Array(wave.prefix(sampleCount)), sampleRate: Double(config.ae.sample_rate))
    }

    private static func noise(_ count: Int) -> [Float] {
        (0..<count).map { _ in sqrt(-2 * log(Float.random(in: 0.0001...1))) * cos(2 * .pi * Float.random(in: 0...1)) }
    }
}
