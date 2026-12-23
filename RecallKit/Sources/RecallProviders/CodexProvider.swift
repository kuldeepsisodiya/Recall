import Foundation
import RecallCore

/// Uses the Codex installed and signed in by the user, through its app-server protocol.
public struct CodexProvider: TutorProvider {
    public let id = "codex"
    public let displayName = "Codex"
    private let model: String?

    public init(model: String? = nil) { self.model = model }

    public func availability() async -> ProviderAvailability {
        guard let executable = AgentLocator.find("codex"),
              let version = await AgentLocator.run(executable, ["--version"]) else {
            return .unavailable(reason: "Codex isn’t installed.")
        }
        return .available(detail: version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func openSession(instructions: String) async throws -> any TutorSession {
        guard let executable = AgentLocator.find("codex") else { throw ProviderError.notInstalled(displayName) }
        // Fail closed: without the list we can't switch off the user's MCP servers.
        // Features are switched off here too, so plugin-provided servers (already disabled) aren't listed.
        guard let listing = await AgentLocator.run(executable, ["mcp", "list", "--json"] + Self.featureArguments),
              let servers = Self.serverNames(from: listing) else {
            throw ProviderError.launchFailed("Recall couldn’t check which Codex tools to turn off.")
        }
        let process = try AgentProcess(executable: executable, arguments: Self.arguments(disabling: servers))
        let session = CodexSession(process: process)
        do { try await session.start(instructions: instructions, model: model) } catch {
            await session.close()
            throw error
        }
        return session
    }

    static let disabledFeatures = [
        "shell_tool", "unified_exec", "apps", "plugins", "hooks", "browser_use", "browser_use_external",
        "in_app_browser", "computer_use", "image_generation", "view_image", "multi_agent", "skill_search", "tool_suggest",
    ]

    static let featureArguments = disabledFeatures.flatMap { ["--disable", $0] }

    static func serverNames(from listing: String) -> [String]? {
        guard let entries = try? JSONSerialization.jsonObject(with: Data(listing.utf8)) as? [[String: Any]] else { return nil }
        let names = entries.compactMap { $0["name"] as? String }
        return names.count == entries.count ? names : nil
    }

    static func arguments(disabling servers: [String]) -> [String] {
        ["app-server"]
            + featureArguments
            + ["-c", "web_search=\"disabled\""]
            + servers.flatMap { ["-c", "mcp_servers.\($0).enabled=false"] }
    }
}

actor CodexSession: TutorSession {
    private let process: AgentProcess
    private var gate = TurnGate()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<String?, any Error>] = [:]
    private var threadID = ""
    private var turnID: String?
    private var interruptWhenStarted = false
    private var interrupted = false
    private var closed = false

    init(process: AgentProcess) { self.process = process }

    func start(instructions: String, model: String?) async throws {
        let lines = process.lines
        Task { [weak self] in
            for await line in lines { await self?.handle(line) }
            await self?.processEnded()
        }
        _ = try await request("initialize", ["clientInfo": ["name": "recall", "title": "Recall", "version": "0.1"]])
        try process.write(["method": "initialized"])
        var params: [String: Any] = [
            "baseInstructions": instructions, "sandbox": "read-only", "approvalPolicy": "never", "ephemeral": true,
        ]
        if let model { params["model"] = model }
        guard let id = try await request("thread/start", params) else {
            throw ProviderError.launchFailed("Codex didn’t open a conversation.")
        }
        threadID = id
    }

    func send(_ message: String) async -> AsyncThrowingStream<String, any Error> {
        while gate.isBusy { await withCheckedContinuation { gate.wait($0) } }
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: String.self)
        guard !closed else {
            continuation.finish(throwing: ProviderError.disconnected("Start a new session."))
            return stream
        }
        turnID = nil
        interruptWhenStarted = false
        interrupted = false
        gate.begin(continuation)
        let params: [String: Any] = [
            "threadId": threadID, "effort": "low", "input": [["type": "text", "text": message]],
        ]
        Task {
            do { _ = try await request("turn/start", params) } catch { gate.end(throwing: error) }
        }
        return stream
    }

    func interrupt() {
        guard gate.isBusy, !interrupted else { return }
        interrupted = true
        gate.detach()
        if let turnID { sendInterrupt(turnID) } else { interruptWhenStarted = true }
    }

    func close() {
        closed = true
        process.terminate()
        failPending()
        gate.end()
    }

    private func sendInterrupt(_ turnID: String) {
        nextID += 1
        try? process.write(["id": nextID, "method": "turn/interrupt", "params": ["threadId": threadID, "turnId": turnID]])
    }

    private func request(_ method: String, _ params: [String: Any]) async throws -> String? {
        nextID += 1
        let id = nextID
        let message: [String: Any] = ["id": id, "method": method, "params": params]
        guard !closed else { throw ProviderError.disconnected("Start a new session.") }
        let data = try JSONSerialization.data(withJSONObject: message)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                try process.write(object)
            } catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
            }
        }
    }

    private func handle(_ line: Data) {
        switch CodexEventParser.parse(line) {
        case .text(let text): gate.yield(text)
        case .turnStarted(let id):
            turnID = id
            if interruptWhenStarted { interruptWhenStarted = false; sendInterrupt(id) }
        case .turnEnded: gate.end()
        case .turnFailed(let message): gate.end(throwing: ProviderError.failed(message))
        case .response(let id, let thread, let error):
            guard let continuation = pending.removeValue(forKey: id) else { return }
            if let error { continuation.resume(throwing: ProviderError.failed(error)) } else { continuation.resume(returning: thread) }
        case .permissionRequest(let id, let isNumeric):
            let reply: Any = isNumeric ? (Int(id) ?? 0) : id
            try? process.write(["id": reply, "error": ["code": -32000, "message": "Recall does not allow agent actions."]])
        case nil: break
        }
    }

    private func failPending() {
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: ProviderError.disconnected("Start a new session.")) }
    }

    private func processEnded() {
        let error = closed ? nil : ProviderError.disconnected("Check that Codex is signed in.")
        closed = true
        failPending()
        gate.end(throwing: error)
    }
}
