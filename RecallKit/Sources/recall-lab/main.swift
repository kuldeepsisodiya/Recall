import Foundation

/// Validation tool for M0. Every command exercises real services.
let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "provider":
    try await ProviderLab.run(arguments.dropFirst().first ?? "claude")
case "assets":
    await SpeechLab.assets()
case "stt" where arguments.count > 2:
    let vocabulary = ProcessInfo.processInfo.environment["VOCAB"]?.split(separator: ",").map(String.init) ?? []
    try await SpeechLab.transcribe(locale: arguments[1], files: Array(arguments.dropFirst(2)), vocabulary: vocabulary)
case "voice" where arguments.count > 2:
    try await SpeechLab.speak(engine: arguments[1], sentences: Array(arguments.dropFirst(2)))
case "ask" where arguments.count > 2:
    let flags = arguments.filter { $0.hasPrefix("--") }
    let rest = arguments.dropFirst().filter { !$0.hasPrefix("--") }
    try await ProviderLab.ask(pdf: rest[0], questions: Array(rest.dropFirst()),
                              codex: flags.contains("--codex"),
                              model: flags.first { $0.hasPrefix("--model=") }.map { String($0.dropFirst(8)) }, interrupted: flags.contains("--interrupted"), spoken: flags.contains("--spoken"))
case "eval" where arguments.count == 3:
    try await LibraryLab.evaluate(pdf: arguments[1], questions: arguments[2])
case "heard" where arguments.count == 3:
    try await LibraryLab.heard(pdf: arguments[1], lines: arguments[2])
case "search" where arguments.count > 2:
    try await LibraryLab.run(pdf: arguments[1], questions: Array(arguments.dropFirst(2)))
default:
    print("usage: recall-lab provider <claude|codex> | assets | stt <locale> <files> | search <pdf> <questions>")
}
