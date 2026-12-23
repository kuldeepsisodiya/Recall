import Foundation
import RecallCore
import RecallProviders

/// Validation tool for M0. Every command exercises real services.
let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "provider":
    try await ProviderLab.run(arguments.dropFirst().first ?? "claude")
default:
    print("usage: recall-lab provider <claude|codex>")
}
