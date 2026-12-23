import Foundation
import Observation
import RecallAudio
import RecallCore
import RecallLibrary
import RecallLive
import RecallProviders
import RecallVoices

@MainActor
@Observable
final class AppModel {
    enum Section: Hashable { case live, library }

    struct OpenSource: Identifiable, Equatable {
        var passage: SourcePassage
        var url: URL
        var id: Int64 { passage.id }
    }

    let providers: [any TutorProvider] = [ClaudeCodeProvider(), CodexProvider()]
    private(set) var availability: [String: ProviderAvailability] = [:]
    private(set) var providerID: String?
    private(set) var session: LiveSession?

    private(set) var folder: URL?
    private(set) var documents: [LibraryIndex.Document] = []
    private(set) var indexing: LibraryIndex.Progress?
    private(set) var indexProblems: [String] = []
    private(set) var hasNaturalVoice = false

    var section = Section.live
    var source: OpenSource?
    var isAddingBooks = false
    var problem: String?

    var language: SpeechLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "language")
            session?.language = language
        }
    }
    var voiceName: String {
        didSet {
            defaults.set(voiceName, forKey: "voice")
            Task { await newConversation() }
        }
    }
    var speaksAnswers: Bool {
        didSet {
            defaults.set(speaksAnswers, forKey: "speaksAnswers")
            session?.speaksAnswers = speaksAnswers
        }
    }

    private let defaults = UserDefaults.standard
    private let support: URL = {
        #if DEBUG
        // Lets tests run against their own library.
        if let path = ProcessInfo.processInfo.environment["RECALL_SUPPORT"] { return URL(filePath: path) }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Recall")
    }()
    private var index: LibraryIndex?
    private var indexTask: Task<Void, Never>?
    private var hasStarted = false

    init() {
        language = defaults.string(forKey: "language").flatMap(SpeechLanguage.init) ?? .hinglish
        voiceName = defaults.string(forKey: "voice") ?? "F1"
        speaksAnswers = defaults.object(forKey: "speaksAnswers") as? Bool ?? true
        providerID = defaults.string(forKey: "provider")
    }

    var provider: (any TutorProvider)? { providers.first { $0.id == providerID } }

    static func company(for providerID: String) -> String { providerID == "codex" ? "OpenAI" : "Anthropic" }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        do {
            index = try LibraryIndex(url: support.appending(path: "library.sqlite"))
            documents = try await index?.documents() ?? []
        } catch {
            problem = "Your library couldn’t be opened. \(error.localizedDescription)"
        }
        if let bookmark = defaults.data(forKey: "folder") {
            var isStale = false
            folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["RECALL_FOLDER"] {
            addBooks(from: URL(filePath: path))
        }
        #endif
        await newConversation()
        await refreshProviders()
    }

    // MARK: AI

    func refreshProviders() async {
        for provider in providers { availability[provider.id] = await provider.availability() }
    }

    func connect(_ id: String) async {
        providerID = id
        defaults.set(id, forKey: "provider")
        await newConversation()
    }

    func disconnect() async {
        await session?.end()
        session = nil
        providerID = nil
        defaults.removeObject(forKey: "provider")
    }

    func newConversation() async {
        await session?.end()
        session = nil
        source = nil
        guard let provider else { return }
        let voice = SupertonicVoice(folder: support.appending(path: "Voices/supertonic-3"), voice: voiceName)
        hasNaturalVoice = await voice.isReady()
        let system = SystemVoice()
        let session = LiveSession(
            provider: provider, library: index.map(LibrarySearch.init), transcription: AppleTranscriptionEngine(),
            voice: hasNaturalVoice ? voice : system, fallbackVoice: hasNaturalVoice ? system : nil, audio: VoiceAudio())
        session.language = language
        session.speaksAnswers = speaksAnswers
        self.session = session
        Task { await session.warmUp() }
        if hasNaturalVoice { Task { try? await voice.warmUp() } }
    }

    func toggleMicrophone() {
        guard let session else { return }
        Task { await session.setMicrophone(on: !session.isMicrophoneOn) }
    }

    // MARK: Library

    /// Adds one PDF, or follows a folder of them.
    func add(_ url: URL) {
        guard url.hasDirectoryPath || url.pathExtension.lowercased() != "pdf" else { return addBooks(from: url) }
        folder = url
        defaults.set(try? url.bookmarkData(), forKey: "folder")
        checkFolder()
    }

    func checkFolder() { if let folder { addBooks(from: folder) } }

    private func addBooks(from source: URL) {
        guard let index else { return }
        indexTask?.cancel()
        indexProblems = []
        indexTask = Task { [weak self] in
            let files = source.pathExtension.lowercased() == "pdf" ? [source] : await Self.pdfs(in: source)
            guard let self else { return }
            if files.isEmpty { indexProblems = ["No PDF files were found in “\(source.lastPathComponent)”."] }
            for file in files {
                guard !Task.isCancelled else { return }
                do {
                    _ = try await index.add(file) { [weak self] progress in Task { @MainActor in self?.show(progress) } }
                    documents = try await index.documents()
                } catch is CancellationError { return } catch {
                    indexProblems.append("\(file.lastPathComponent): \(error.localizedDescription)")
                }
            }
            indexTask = nil
            indexing = nil
        }
    }

    func remove(_ document: LibraryIndex.Document) async {
        do {
            try await index?.remove(document.id)
            documents = try await index?.documents() ?? []
            if source?.passage.documentID == document.id { source = nil }
        } catch { problem = error.localizedDescription }
    }

    func open(_ passage: SourcePassage) async {
        guard let url = try? await index?.location(of: passage.documentID), FileManager.default.fileExists(atPath: url.path) else {
            problem = "“\(passage.documentTitle)” has moved. Add it again to reconnect it."
            return
        }
        source = OpenSource(passage: passage, url: url)
    }

    private func show(_ progress: LibraryIndex.Progress) { if indexTask != nil { indexing = progress } }

    @concurrent
    private static func pdfs(in folder: URL) async -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var result: [URL] = []
        while let file = files?.nextObject() as? URL, result.count < 2_000 {
            if file.pathExtension.lowercased() == "pdf" { result.append(file) }
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

private struct LibrarySearch: PassageFinding {
    let index: LibraryIndex
    func passages(for question: String) async throws -> [SourcePassage] { try await index.search(question) }
    func spokenHints(for question: String) async throws -> SpokenHints { try await index.spokenHints(for: question) }
}

extension LiveSession {
    var isAnswering: Bool { phase == .thinking || phase == .speaking }
}
