import Foundation
import Observation
import OSLog
import RecallAudio
import RecallCore
import RecallLibrary

/// Finds passages for a question.
public protocol PassageFinding: Sendable {
    func passages(for question: String) async throws -> [SourcePassage]
    /// Help with technical words the microphone misheard.
    func spokenHints(for question: String) async throws -> SpokenHints
}

public extension PassageFinding {
    func spokenHints(for question: String) async throws -> SpokenHints { SpokenHints() }
}

public struct LiveMessage: Identifiable, Sendable, Equatable {
    public enum Role: Sendable, Equatable { case student, tutor }

    public struct Sentence: Identifiable, Sendable, Equatable {
        public let id: Int
        public var text: String
        /// Positions in the message's `sources`.
        public var citations: [Int] = []
        public var wasHeard = false
    }

    public let id: UUID
    public let role: Role
    public var sentences: [Sentence]
    public var sources: [SourcePassage] = []
    public var wasInterrupted = false

    public var text: String { sentences.map(\.text).joined(separator: " ") }
}

/// One spoken or typed conversation with the tutor.
///
/// Every turn has a number. Work that finishes for an older turn is ignored, so nothing from an
/// interrupted answer can reach the speaker or the transcript.
@MainActor
@Observable
public final class LiveSession {
    public enum Phase: Sendable, Equatable { case idle, listening, thinking, speaking }

    public private(set) var phase = Phase.idle
    public private(set) var messages: [LiveMessage] = []
    /// What the student is saying right now.
    public private(set) var partialSpeech = ""
    public private(set) var speakingSentence: LiveMessage.Sentence.ID?
    public private(set) var inputLevel: Float = 0
    public private(set) var isMicrophoneOn = false
    public private(set) var problem: String?
    /// Time from the end of the question to the first sound, for diagnostics.
    public private(set) var lastResponseDelay: Duration?
    public var speaksAnswers = true
    public var language = SpeechLanguage.hinglish

    private let provider: any TutorProvider
    private let library: (any PassageFinding)?
    private let transcription: any TranscriptionEngine
    private let voice: any VoiceEngine
    private let fallbackVoice: (any VoiceEngine)?
    private let audio: any ConversationAudio

    private var tutor: (any TutorSession)?
    private var opening: Task<any TutorSession, any Error>?
    private var turn = 0
    private var turnTask: Task<Void, Never>?
    private var listenTask: Task<Void, Never>?
    private var utteranceTask: Task<Void, Never>?
    private var utterance: AsyncStream<AudioChunk>.Continuation?
    private var utteranceHasSpeech = false
    private var activity = SpeechActivity()
    private var isAudioRunning = false
    private var audioStart: Task<Void, any Error>?
    private var audioIdle: Task<Void, Never>?
    private var stopping: Task<Void, Never>?
    private var isDucked = false
    private var queuedSentences = 0
    private var answerComplete = false
    private var unheardText: String?
    private var questionEnded: ContinuousClock.Instant? { didSet { stages = [] } }
    private var stages: Set<String> = []

    /// Timings only. Never log what was said.
    private static let log = Logger(subsystem: "app.recall.mac", category: "live")
    static let endOfTurnSilence: TimeInterval = 0.9

    public init(
        provider: any TutorProvider, library: (any PassageFinding)?, transcription: any TranscriptionEngine,
        voice: any VoiceEngine, fallbackVoice: (any VoiceEngine)?, audio: any ConversationAudio
    ) {
        self.provider = provider
        self.library = library
        self.transcription = transcription
        self.voice = voice
        self.fallbackVoice = fallbackVoice
        self.audio = audio
    }

    // MARK: Controls

    /// Starts the tutor early so the first question doesn't wait for it. Failures show up when asking.
    public func warmUp() async { _ = try? await connectedTutor() }

    private func connectedTutor() async throws -> any TutorSession {
        if let tutor { return tutor }
        let task = opening ?? Task { [provider] in try await provider.openSession(instructions: TutorPrompt.instructions) }
        opening = task
        defer { if opening == task { opening = nil } }
        let session = try await task.value
        if opening == task { tutor = session }
        return session
    }

    /// - Parameter spoken: The question came through the microphone, so technical words may be misheard.
    public func ask(_ question: String, spoken: Bool = false) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        interrupt()
        problem = nil
        turn += 1
        let current = turn
        messages.append(LiveMessage(id: UUID(), role: .student, sentences: [.init(id: 0, text: question)]))
        phase = .thinking
        questionEnded = .now
        turnTask = Task { await run(question, spoken: spoken, turn: current) }
    }

    /// Stops the current answer at once. The conversation continues from what was heard.
    public func interrupt() {
        guard phase == .thinking || phase == .speaking else { return }
        turn += 1
        turnTask?.cancel()
        turnTask = nil
        audio.stopPlayback()
        isDucked = false
        queuedSentences = 0
        speakingSentence = nil
        if let last = messages.indices.last, messages[last].role == .tutor {
            messages[last].wasInterrupted = true
            if speaksAnswers { unheardText = messages[last].sentences.filter { !$0.wasHeard }.map(\.text).joined(separator: " ") }
        }
        phase = isMicrophoneOn ? .listening : .idle
        let tutor = tutor
        stopping = Task { await tutor?.interrupt() }
    }

    public func setMicrophone(on: Bool) async {
        guard on != isMicrophoneOn else { return }
        if on {
            do {
                guard await transcription.supports(language) else { throw SpeechError.languageUnavailable(language) }
                try await transcription.prepare(language)
                interrupt()
                audioIdle?.cancel()
                let stream = try await audio.start(capturing: true)
                isAudioRunning = true
                isMicrophoneOn = true
                problem = nil
                phase = .listening
                activity = SpeechActivity()
                beginUtterance()
                listenTask = Task { [weak self] in
                    for await chunk in stream { self?.hear(chunk) }
                    self?.microphoneEnded()
                }
            } catch { problem = error.localizedDescription }
        } else {
            stopListening()
        }
    }

    public func end() async {
        interrupt()
        stopListening()
        let unfinished = opening
        opening = nil
        await tutor?.close()
        tutor = nil
        if let late = try? await unfinished?.value { await late.close() }
    }

    private func stopListening() {
        isMicrophoneOn = false
        listenTask?.cancel()
        listenTask = nil
        discardUtterance()
        inputLevel = 0
        if phase == .speaking || phase == .thinking { interrupt() }
        stopAudio()
        phase = .idle
    }

    private func microphoneEnded() {
        guard isMicrophoneOn else { return }
        stopListening()
        problem = "The microphone stopped. Turn it on again to continue."
    }

    // MARK: Listening

    private func hear(_ chunk: AudioChunk) {
        guard isMicrophoneOn else { return }
        activity.process(chunk)
        inputLevel = min(activity.level * 8, 1)
        utterance?.yield(chunk)

        if phase == .speaking {
            // Lower the voice as soon as someone may be talking; stop only once words are recognised.
            if activity.isSpeaking, !isDucked {
                isDucked = true
                audio.setPlaybackVolume(0.25)
            } else if isDucked, activity.silentFor > 0.7 {
                isDucked = false
                audio.setPlaybackVolume(1)
            }
        }
        if utteranceHasSpeech, activity.silentFor >= Self.endOfTurnSilence { finishUtterance() }
    }

    private func beginUtterance() {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        utterance = continuation
        utteranceHasSpeech = false
        utteranceTask = Task { [weak self] in await self?.transcribe(stream) }
    }

    private func discardUtterance() {
        utteranceTask?.cancel()
        utteranceTask = nil
        utterance?.finish()
        utterance = nil
        partialSpeech = ""
    }

    /// Closes the current utterance so the engine finalises it, and starts catching the next one.
    private func finishUtterance() {
        utterance?.finish()
        questionEnded = .now
        beginUtterance()
    }

    private func transcribe(_ stream: AsyncStream<AudioChunk>) async {
        var final = ""
        do {
            for try await result in try await transcription.transcribe(stream, language: language, vocabulary: vocabulary) {
                guard !Task.isCancelled else { return }
                if result.isFinal { final += result.text }
                let heard = (result.isFinal ? final : final + result.text).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !heard.isEmpty, !isEcho(heard) else { continue }
                if phase == .speaking || phase == .thinking { interrupt() }
                utteranceHasSpeech = true
                partialSpeech = heard
            }
        } catch is CancellationError { return } catch {
            guard isMicrophoneOn else { return }
            stopListening()
            problem = error.localizedDescription
            return
        }
        guard !Task.isCancelled, isMicrophoneOn else { return }
        partialSpeech = ""
        let question = final.trimmingCharacters(in: .whitespacesAndNewlines)
        if !question.isEmpty, !isEcho(question) { ask(question, spoken: true) }
    }

    /// Terms from the current topic help recognition with technical words.
    private var vocabulary: [String] {
        let words = messages.suffix(4).flatMap(\.sources).flatMap { $0.text.split { !$0.isLetter } }
        return Array(Set(words.filter { $0.count > 7 }.map(String.init)).prefix(80))
    }

    /// True if the microphone picked up Recall's own voice.
    private func isEcho(_ heard: String) -> Bool {
        guard phase == .speaking, let message = messages.last, message.role == .tutor else { return false }
        let spoken = Set(Self.words(message.text))
        let words = Self.words(heard)
        guard !words.isEmpty else { return true }
        return Double(words.count { spoken.contains($0) }) / Double(words.count) > 0.6
    }

    /// Lowercase Latin words, so Devanagari answers compare with romanised recognition.
    static func words(_ text: String) -> [String] {
        let latin = text.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? text
        return latin.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    // MARK: Answering

    private func run(_ question: String, spoken: Bool, turn current: Int) async {
        do {
            let hints = spoken ? try await library?.spokenHints(for: question) : nil
            let search = ([searchText(for: question)] + (hints?.soundalikes.flatMap(\.terms) ?? [])).joined(separator: " ")
            let passages = try await library?.passages(for: search) ?? []
            guard current == turn else { return }
            mark("search")
            let tutor = try await connectedTutor()
            guard current == turn else { return }
            mark("tutor")
            // The previous answer must be fully stopped, or the stop could hit this question.
            await stopping?.value
            guard current == turn else { return }
            if speaksAnswers { startPlayback() }
            let prompt = TutorPrompt.message(question: question, passages: passages, unheard: unheardText, spoken: hints)
            unheardText = nil
            answerComplete = false
            messages.append(LiveMessage(id: UUID(), role: .tutor, sentences: [], sources: passages))

            // Speech is generated one sentence at a time, while later text is still arriving.
            let (sentences, queue) = AsyncStream.makeStream(of: LiveMessage.Sentence.self)
            let speaker = Task { [weak self] in
                for await sentence in sentences { await self?.speak(sentence, turn: current) }
            }
            defer { queue.finish() }

            var splitter = SentenceSplitter()
            for try await text in await tutor.send(prompt) {
                guard current == turn else { speaker.cancel(); return }
                mark("text")
                for sentence in splitter.append(text) { add(sentence, sources: passages.count, to: queue) }
            }
            guard current == turn else { speaker.cancel(); return }
            if let rest = splitter.finish() { add(rest, sources: passages.count, to: queue) }
            queue.finish()
            await speaker.value
            guard current == turn else { return }
            answerComplete = true
            if messages.last?.sentences.isEmpty == true {
                messages.removeLast()
                problem = "The tutor didn’t return an answer. Try asking again."
            }
            finishIfDone()
        } catch {
            guard current == turn, !(error is CancellationError) else { return }
            await tutor?.close()
            tutor = nil
            if messages.last?.role == .tutor, messages.last?.sentences.isEmpty == true { messages.removeLast() }
            problem = error.localizedDescription
            answerComplete = true
            finishIfDone()
        }
    }

    /// "How do I prevent it?" names no topic, so short follow-ups search with the last exchange too.
    private func searchText(for question: String) -> String {
        guard QueryTerms.extract(from: question).count < 3 else { return question }
        let earlier = messages.dropLast()
        let lastQuestion = earlier.last { $0.role == .student }?.text
        let tutorQuestion = earlier.last { $0.role == .tutor }?.sentences.last { $0.text.hasSuffix("?") }?.text
        return [question, lastQuestion, tutorQuestion].compactMap { $0 }.joined(separator: " ")
    }

    private func add(_ raw: String, sources: Int, to queue: AsyncStream<LiveMessage.Sentence>.Continuation) {
        var filter = CitationFilter(sourceCount: sources)
        var output = filter.append(raw)
        output.text += filter.finish().text
        let text = output.text.replacing(/\s+([.,!?।])/) { "\($0.1)" }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = messages.indices.last else { return }
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else {
            // A marker written after the full stop belongs to the sentence before it.
            if let previous = messages[last].sentences.indices.last { messages[last].sentences[previous].citations += output.citations.map { $0 - 1 } }
            return
        }
        let sentence = LiveMessage.Sentence(id: messages[last].sentences.count, text: text, citations: output.citations.map { $0 - 1 })
        messages[last].sentences.append(sentence)
        mark("sentence")
        if speaksAnswers { queue.yield(sentence) }
    }

    /// Wakes the output device while the tutor is already working on the answer.
    private func startPlayback() {
        audioIdle?.cancel()
        guard !isAudioRunning, audioStart == nil else { return }
        audioStart = Task {
            defer { audioStart = nil }
            _ = try await audio.start(capturing: false)
            isAudioRunning = true
            mark("audio")
        }
    }

    private func stopAudio() {
        audioIdle?.cancel()
        audioStart?.cancel()
        audioStart = nil
        audio.stop()
        isAudioRunning = false
    }

    private func speak(_ sentence: LiveMessage.Sentence, turn current: Int) async {
        guard current == turn, !Task.isCancelled else { return }
        var result: AudioChunk?
        for engine in [voice, fallbackVoice].compactMap({ $0 }) where result == nil {
            result = try? await engine.synthesize(sentence.text, language: language)
        }
        guard current == turn, !Task.isCancelled else { return }
        guard let result else {
            problem = "The voice couldn’t read part of this answer."
            return
        }
        do {
            try await audioStart?.value
            guard current == turn, isAudioRunning else { return }
            try audio.play(result) { [weak self] in self?.heard(sentence.id, turn: current) }
            queuedSentences += 1
            if phase != .speaking {
                phase = .speaking
                speakingSentence = sentence.id
                if let questionEnded {
                    let delay = ContinuousClock.now - questionEnded
                    lastResponseDelay = delay
                    Self.log.notice("First audio after \(delay / .milliseconds(1), format: .fixed(precision: 0)) ms")
                }
                questionEnded = nil
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func heard(_ id: LiveMessage.Sentence.ID, turn current: Int) {
        guard current == turn, let last = messages.indices.last, messages[last].sentences.indices.contains(id) else { return }
        messages[last].sentences[id].wasHeard = true
        queuedSentences -= 1
        speakingSentence = messages[last].sentences.indices.contains(id + 1) ? id + 1 : nil
        finishIfDone()
    }

    /// Logs when a stage of the current answer is first reached.
    private func mark(_ stage: String) {
        guard let questionEnded, !stages.contains(stage) else { return }
        stages.insert(stage)
        Self.log.info("\(stage, privacy: .public) at \((.now - questionEnded) / .milliseconds(1), format: .fixed(precision: 0)) ms")
    }

    private func finishIfDone() {
        guard answerComplete, queuedSentences <= 0 else { return }
        queuedSentences = 0
        speakingSentence = nil
        phase = isMicrophoneOn ? .listening : .idle
        guard !isMicrophoneOn, isAudioRunning else { return }
        // Stay ready for a follow-up, then release the output device.
        audioIdle = Task {
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled, phase == .idle, !isMicrophoneOn { stopAudio() }
        }
    }
}
