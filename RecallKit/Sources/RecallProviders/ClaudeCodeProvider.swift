import Foundation
import RecallCore

/// Uses the Claude Code installed and signed in by the user. Recall never sees its credentials.
public struct ClaudeCodeProvider: TutorProvider {
    public let id = "claude-code"
    public let displayName = "Claude Code"
    private let model: String?

    public init(model: String? = nil) { self.model = model }

    public func availability() async -> ProviderAvailability {
        guard let executable = AgentLocator.find("claude"),
              let version = await AgentLocator.run(executable, ["--version"]) else {
            return .unavailable(reason: "Claude Code isn’t installed.")
        }
        return .available(detail: version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func openSession(instructions: String) async throws -> any TutorSession {
        guard let executable = AgentLocator.find("claude") else { throw ProviderError.notInstalled(displayName) }
        let process = try AgentProcess(executable: executable, arguments: Self.arguments(instructions: instructions, model: model))
        let session = ClaudeCodeSession(process: process)
        await session.start()
        return session
    }

    /// No tools, MCP servers, user settings, or saved transcripts.
    static func arguments(instructions: String, model: String?) -> [String] {
        var arguments = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--include-partial-messages", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
            "--no-session-persistence", "--system-prompt", instructions,
            // Long thinking before the first word breaks the rhythm of a spoken conversation.
            "--effort", "low",
        ]
        if let model { arguments += ["--model", model] }
        return arguments
    }
}

actor ClaudeCodeSession: TutorSession {
    private let process: AgentProcess
    private var gate = TurnGate()
    private var interrupted = false
    private var closed = false

    init(process: AgentProcess) { self.process = process }

    func start() {
        let lines = process.lines
        Task { [weak self] in
            for await line in lines { await self?.handle(line) }
            await self?.processEnded()
        }
    }

    func send(_ message: String) async -> AsyncThrowingStream<String, any Error> {
        while gate.isBusy { await withCheckedContinuation { gate.wait($0) } }
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: String.self)
        guard !closed else {
            continuation.finish(throwing: ProviderError.disconnected("Start a new session."))
            return stream
        }
        interrupted = false
        gate.begin(continuation)
        do {
            try process.write(["type": "user", "message": ["role": "user", "content": message]])
        } catch { gate.end(throwing: error) }
        return stream
    }

    func interrupt() {
        guard gate.isBusy, !interrupted else { return }
        interrupted = true
        gate.detach()
        try? process.write([
            "type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"],
        ])
    }

    func close() {
        closed = true
        process.terminate()
        gate.end()
    }

    private func handle(_ line: Data) {
        switch ClaudeEventParser.parse(line, interrupted: interrupted) {
        case .text(let text): gate.yield(text)
        case .turnEnded: gate.end()
        case .turnFailed(let message): gate.end(throwing: ProviderError.failed(message))
        default: break
        }
    }

    private func processEnded() {
        let error = closed ? nil : ProviderError.disconnected("Check that Claude Code is signed in.")
        closed = true
        gate.end(throwing: error)
    }
}
