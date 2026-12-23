import AVFAudio
import Foundation
import RecallAudio
import RecallVoices
import Speech

enum SpeechLab {
    /// recall-lab stt <locale> <file...>: transcribes files as if they came from the microphone.
    static func transcribe(locale: String, files: [String], vocabulary: [String]) async throws {
        let engine = AppleTranscriptionEngine()
        for path in files {
            let file = try AVAudioFile(forReading: URL(filePath: path))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { continue }
            try file.read(into: buffer)
            guard let audio = AudioChunk(buffer) else { continue }
            let (stream, feed) = AsyncStream.makeStream(of: AudioChunk.self)
            let size = Int(audio.sampleRate / 10)
            for start in stride(from: 0, to: audio.samples.count, by: size) {
                feed.yield(AudioChunk(samples: Array(audio.samples[start..<min(start + size, audio.samples.count)]), sampleRate: audio.sampleRate))
            }
            feed.finish()
            var text = ""
            for try await result in try await engine.transcribe(stream, locale: Locale(identifier: locale), vocabulary: vocabulary) where result.isFinal {
                text += result.text
            }
            print("\(locale)\t\(URL(filePath: path).deletingPathExtension().lastPathComponent)\t\(text)")
        }
    }

    static func assets() async {
        for id in ["en_IN", "hi_IN", "mul_IN"] {
            let transcriber = SpeechTranscriber(locale: Locale(identifier: id), preset: .progressiveTranscription)
            print(id, await AssetInventory.status(forModules: [transcriber]))
        }
    }

    /// recall-lab voice <supertonic|system> <text...>: writes WAV files and reports speed.
    static func speak(engine name: String, sentences: [String]) async throws {
        let model = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache/supertonic3")
        let steps = Int(ProcessInfo.processInfo.environment["STEPS"] ?? "") ?? 8
        let clock = ContinuousClock()
        var start = clock.now
        let engine: any VoiceEngine
        if name == "system" { engine = SystemVoice() } else {
            let voice = SupertonicVoice(folder: model, voice: ProcessInfo.processInfo.environment["VOICE"] ?? "F1", steps: steps)
            try await voice.warmUp()
            engine = voice
        }
        print("load:", clock.now - start)
        let folder = URL(filePath: "lab-output")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (number, sentence) in sentences.enumerated() {
            start = clock.now
            let audio = try await engine.synthesize(sentence, language: .hinglish)
            let took = (clock.now - start) / .seconds(1)
            print(String(format: "%.3f s for %.2f s of audio (%.2fx)", took, audio.duration, took / audio.duration), sentence.prefix(50))
            guard let buffer = audio.makeBuffer() else { continue }
            let file = try AVAudioFile(forWriting: folder.appending(path: "\(name)-\(number + 1).wav"), settings: buffer.format.settings)
            try file.write(from: buffer)
        }
    }
}
