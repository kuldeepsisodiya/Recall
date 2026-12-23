import AVFAudio
import AVFoundation
import Foundation

/// Microphone and speaker access for a conversation. Replaceable in tests.
@MainActor
public protocol ConversationAudio: AnyObject {
    /// Starts playback, and the microphone when `capturing`. Returns microphone audio.
    func start(capturing: Bool) async throws -> AsyncStream<AudioChunk>
    func stop()
    /// Queues audio; `finished` runs once it has actually been heard, not when it's stopped.
    func play(_ audio: AudioChunk, finished: @escaping @MainActor @Sendable () -> Void) throws
    func stopPlayback()
    func setPlaybackVolume(_ volume: Float)
}

/// On speakers one engine handles both directions, so Apple's echo cancellation knows what is being played.
/// On headphones the microphone gets its own engine: an engine has one device setting, and choosing the
/// Mac's microphone would also move playback to it.
@MainActor
public final class VoiceAudio: ConversationAudio {
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var capture: AVAudioEngine?
    private var playerFormat: AVAudioFormat?
    private var microphone: AsyncStream<AudioChunk>.Continuation?
    private var capturing = false
    private var running = false
    private var generation = 0
    private var observers: [any NSObjectProtocol] = []
    public private(set) var route = AudioRoute.current()

    public init() {}

    public static func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    public func start(capturing: Bool) async throws -> AsyncStream<AudioChunk> {
        stop()
        if capturing, await !Self.requestMicrophoneAccess() { throw SpeechError.microphoneDenied }
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self, bufferingPolicy: .bufferingNewest(200))
        microphone = continuation
        self.capturing = capturing
        do { try await configure() } catch is CancellationError { throw CancellationError() } catch { stop(); throw error }
        return stream
    }

    public func stop() {
        running = false
        generation += 1
        tearDown()
        microphone?.finish()
        microphone = nil
    }

    public func play(_ audio: AudioChunk, finished: @escaping @MainActor @Sendable () -> Void) throws {
        guard running else { return }
        guard let buffer = audio.makeBuffer() else { throw SpeechError.audioFormat }
        if playerFormat != buffer.format {
            player.stop()
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            playerFormat = buffer.format
        }
        let current = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in if self?.generation == current { finished() } }
        }
        if !player.isPlaying { player.play() }
    }

    public func stopPlayback() {
        generation += 1
        player.stop()
        player.volume = 1
    }

    public func setPlaybackVolume(_ volume: Float) { player.volume = volume }

    private func configure() async throws {
        let current = generation
        let parts = try await Self.build(capturing: capturing, microphone: microphone)
        // Someone stopped or restarted audio while the device was waking up.
        guard current == generation else {
            parts.shutDown()
            throw CancellationError()
        }
        engine = parts.engine
        player = parts.player
        capture = parts.capture
        route = parts.route
        playerFormat = nil
        running = true

        // Fires when headphones connect or disconnect; the engine has already stopped by then.
        observers = [parts.engine, parts.capture].compactMap(\.self).map { source in
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: source, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.recover() }
            }
        }
    }

    /// A started engine, handed over once to the main actor.
    private struct Parts: @unchecked Sendable {
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        /// The engine with the microphone tap: `engine` itself on speakers, a separate one on headphones.
        let capture: AVAudioEngine?
        let route: AudioRoute

        func shutDown() {
            capture?.inputNode.removeTap(onBus: 0)
            capture?.stop()
            engine.stop()
        }
    }

    /// Bluetooth headphones can take seconds to wake, so none of this may block the main thread.
    @concurrent
    private nonisolated static func build(capturing: Bool, microphone: AsyncStream<AudioChunk>.Continuation?) async throws -> Parts {
        let route = AudioRoute.current()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        var capture: AVAudioEngine?
        if capturing {
            // Without echo cancellation the conversation still works by interrupting manually.
            let cancelsEcho = route.needsEchoCancellation && (try? engine.inputNode.setVoiceProcessingEnabled(true)) != nil
            let source = cancelsEcho ? engine : AVAudioEngine()
            let input = source.inputNode
            if cancelsEcho {
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            } else if var device = route.preferredInput, let unit = input.audioUnit {
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                     &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
            // The device's own format; the node's output format can still describe the previous device.
            let format = cancelsEcho ? input.outputFormat(forBus: 0) : input.inputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechError.noInputDevice }
            // Voice processing adds reference channels after the cleaned-up first one.
            installTap(on: input, format: format, firstChannelOnly: cancelsEcho, output: microphone)
            capture = source
        }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        engine.prepare()
        try engine.start()
        let parts = Parts(engine: engine, player: player, capture: capture, route: route)
        if let capture, capture !== engine {
            capture.prepare()
            do { try capture.start() } catch { parts.shutDown(); throw error }
        }
        return parts
    }

    /// The tap block runs on an audio thread, so it must be created outside the main actor.
    private nonisolated static func installTap(
        on node: AVAudioInputNode, format: AVAudioFormat, firstChannelOnly: Bool, output: AsyncStream<AudioChunk>.Continuation?
    ) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            if let chunk = AudioChunk(buffer, firstChannelOnly: firstChannelOnly) { output?.yield(chunk) }
        }
    }

    private func recover() {
        guard running, !engine.isRunning || capture?.isRunning == false || route != AudioRoute.current() else { return }
        running = false
        generation += 1
        tearDown()
        Task { do { try await configure() } catch is CancellationError {} catch { stop() } }
    }

    private func tearDown() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        capture?.inputNode.removeTap(onBus: 0)
        capture?.stop()
        capture = nil
        player.stop()
        engine.stop()
    }
}

/// Decides when someone is talking, relative to the room's own noise.
public struct SpeechActivity: Sendable {
    private var noiseFloor: Float = 0.004
    private var loudFor: TimeInterval = 0
    public private(set) var silentFor: TimeInterval = 0
    public private(set) var level: Float = 0

    public init() {}

    /// Speech has lasted long enough not to be a click or a tap on the desk.
    public var isSpeaking: Bool { loudFor > 0.09 }

    public mutating func process(_ chunk: AudioChunk) {
        guard !chunk.samples.isEmpty else { return }
        let power = chunk.samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.samples.count)
        level = power.squareRoot()
        if level > max(noiseFloor * 3, 0.008) {
            loudFor += chunk.duration
            silentFor = 0
        } else {
            silentFor += chunk.duration
            if silentFor > 0.2 { loudFor = 0 }
            noiseFloor += (level - noiseFloor) * 0.05
        }
    }

    public mutating func reset() { loudFor = 0; silentFor = 0 }
}
