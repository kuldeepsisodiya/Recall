import Foundation

/// Tracks the single running turn of a session and lets the next turn wait for it to end.
struct TurnGate {
    private(set) var continuation: AsyncThrowingStream<String, any Error>.Continuation?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var isBusy = false

    mutating func begin(_ continuation: AsyncThrowingStream<String, any Error>.Continuation) {
        self.continuation = continuation
        isBusy = true
    }

    func yield(_ text: String) { continuation?.yield(text) }

    /// Closes the listener's stream right away; the agent may still be winding down.
    mutating func detach() {
        continuation?.finish()
        continuation = nil
    }

    mutating func end(throwing error: (any Error)? = nil) {
        continuation?.finish(throwing: error)
        continuation = nil
        isBusy = false
        let ready = waiters
        waiters = []
        ready.forEach { $0.resume() }
    }

    mutating func wait(_ waiter: CheckedContinuation<Void, Never>) {
        if isBusy { waiters.append(waiter) } else { waiter.resume() }
    }
}
