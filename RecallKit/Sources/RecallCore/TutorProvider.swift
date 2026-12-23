import Foundation

/// A source of tutor answers. Implementations are interchangeable; nothing above this
/// protocol may depend on a specific agent or API.
public protocol TutorProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    func availability() async -> ProviderAvailability
    func openSession(instructions: String) async throws -> any TutorSession
}

/// One ongoing conversation. Only one turn runs at a time.
public protocol TutorSession: Sendable {
    /// Streams answer text. A stream that ends without throwing either completed or was interrupted.
    func send(_ message: String) async -> AsyncThrowingStream<String, any Error>
    /// Stops the running turn but keeps the conversation usable.
    func interrupt() async
    func close() async
}

public enum ProviderAvailability: Sendable, Equatable {
    case available(detail: String)
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { true } else { false }
    }
}

public enum ProviderError: LocalizedError, Sendable, Equatable {
    case notInstalled(String)
    case launchFailed(String)
    case disconnected(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let name): "\(name) isn’t installed on this Mac."
        case .launchFailed(let detail): "The AI agent couldn’t start. \(detail)"
        case .disconnected(let detail): "The AI agent stopped responding. \(detail)"
        case .failed(let detail): detail
        }
    }
}
