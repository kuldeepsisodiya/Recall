import Foundation
import RecallCore

/// Runs a command-line agent and exchanges newline-delimited JSON with it.
///
/// The child gets an empty working directory and a minimal environment, so nothing from
/// Recall or the user's shell (API keys, project paths) leaks into it.
final class AgentProcess: @unchecked Sendable {
    // `Process` and the handles are only mutated in init; writes are serialised by `lock`.
    private let process = Process()
    private let input = Pipe()
    private let lock = NSLock()
    private let workingDirectory: URL
    let lines: AsyncStream<Data>

    init(executable: URL, arguments: [String]) throws {
        workingDirectory = FileManager.default.temporaryDirectory
            .appending(path: "recall-agent-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: workingDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = AgentLocator.minimalEnvironment()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        lines = stream
        // A write to an agent that has exited must fail, not raise SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        do { try process.run() } catch {
            try? FileManager.default.removeItem(at: workingDirectory)
            throw ProviderError.launchFailed(error.localizedDescription)
        }

        let reader = output.fileHandleForReading
        Thread.detachNewThread {
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[buffer.startIndex..<newline])
                    buffer.removeSubrange(buffer.startIndex...newline)
                    if !line.isEmpty { continuation.yield(line) }
                }
            }
            continuation.finish()
        }
    }

    func write(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        lock.lock()
        defer { lock.unlock() }
        do { try input.fileHandleForWriting.write(contentsOf: data) } catch {
            throw ProviderError.disconnected("Try starting the session again.")
        }
    }

    func terminate() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: workingDirectory)
    }

    deinit { terminate() }
}

/// Finds agents without relying on PATH, which a Finder-launched app doesn't inherit.
public enum AgentLocator {
    static let searchDirectories: [String] = {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.opencode/bin", "\(home)/.bun/bin", "/usr/bin", "/bin"]
    }()

    public static func find(_ name: String) -> URL? {
        searchDirectories.lazy
            .map { URL(filePath: $0).appending(path: name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func minimalEnvironment() -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        var environment = ["PATH": searchDirectories.joined(separator: ":"), "HOME": NSHomeDirectory(), "NO_COLOR": "1"]
        for key in ["USER", "LOGNAME", "TMPDIR", "LANG"] { environment[key] = inherited[key] }
        return environment
    }

    /// Runs a short command and returns its output, or nil if it fails or takes too long.
    static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval = 10) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                let output = Pipe()
                process.executableURL = executable
                process.arguments = arguments
                process.environment = minimalEnvironment()
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return continuation.resume(returning: nil) }
                let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()
                continuation.resume(returning: process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
        }
    }
}
