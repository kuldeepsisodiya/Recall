import RecallCore
import RecallLive
import SwiftUI

struct LiveView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if let session = model.session {
                ConversationView(session: session)
            } else {
                SetupView()
            }
        }
        .navigationTitle("Live")
        .navigationSubtitle(model.session == nil ? "" : model.provider.map { "Taught by \($0.displayName)" } ?? "")
        .toolbar {
            ToolbarItem {
                Button("New Conversation", systemImage: "square.and.pencil") { Task { await model.newConversation() } }
                    .disabled(model.session?.messages.isEmpty ?? true)
                    .help("Start a new conversation")
            }
        }
        .inspector(isPresented: Binding(get: { model.source != nil }, set: { if !$0 { model.source = nil } })) {
            if let source = model.source {
                SourcePanel(source: source).inspectorColumnWidth(min: 320, ideal: 440, max: 720)
            }
        }
    }
}

private struct ConversationView: View {
    @Environment(AppModel.self) private var model
    let session: LiveSession
    @State private var position = ScrollPosition(edge: .bottom)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(session.messages) { message in
                    MessageView(message: message, speaking: message.id == session.messages.last?.id ? session.speakingSentence : nil)
                }
                if !session.partialSpeech.isEmpty { StudentBubble(text: session.partialSpeech).opacity(0.6) }
                if session.phase == .thinking {
                    ProgressView().controlSize(.small).accessibilityLabel("Thinking")
                }
                if let problem = session.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .onChange(of: session.messages.count) { position.scrollTo(edge: .bottom) }
        .onChange(of: session.messages.last?.sentences.count) { position.scrollTo(edge: .bottom) }
        .overlay { if session.messages.isEmpty, session.partialSpeech.isEmpty, session.problem == nil { ReadyView() } }
        .safeAreaInset(edge: .bottom) { ControlBar(session: session) }
        .environment(\.openURL, OpenURLAction { url in
            guard let passage = passage(for: url) else { return .discarded }
            Task { await model.open(passage) }
            return .handled
        })
    }

    private func passage(for url: URL) -> SourcePassage? {
        guard url.scheme == MessageView.linkScheme, let id = url.host().flatMap({ Int64($0) }) else { return nil }
        return session.messages.lazy.flatMap(\.sources).first { $0.id == id }
    }
}

private struct ReadyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            RecallMark().foregroundStyle(.recall).frame(width: 64)
            Text("What are we learning today?").font(.title2.weight(.semibold))
            if model.documents.isEmpty {
                Text("Add your textbooks to get answers with page references.").foregroundStyle(.secondary)
                Button("Add Books…") { model.isAddingBooks = true }
            } else {
                Text("Turn on the microphone and ask in English, Hindi or Hinglish.").foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }
}

private struct StudentBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.fill.tertiary, in: .rect(cornerRadius: 16))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 80)
            .accessibilityLabel("You: \(text)")
    }
}

private struct MessageView: View {
    @Environment(AppModel.self) private var model
    static let linkScheme = "recall-source"
    let message: LiveMessage
    let speaking: LiveMessage.Sentence.ID?

    var body: some View {
        switch message.role {
        case .student: StudentBubble(text: message.text)
        case .tutor:
            VStack(alignment: .leading, spacing: 8) {
                Text(content).font(.title3).lineSpacing(5).textSelection(.enabled)
                if !citedSources.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(citedSources) { source in
                            Button { Task { await model.open(source) } } label: {
                                Label("\(source.documentTitle), p. \(source.displayPage)", systemImage: "book.pages").lineLimit(1)
                            }
                            .help("Show this page")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if message.wasInterrupted { Text("Stopped").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var citedSources: [SourcePassage] {
        let cited = Set(message.sentences.flatMap(\.citations))
        return message.sources.indices.filter(cited.contains).map { message.sources[$0] }
    }

    private var content: AttributedString {
        var result = AttributedString()
        for sentence in message.sentences {
            var text = AttributedString(sentence.text)
            if sentence.id == speaking { text.backgroundColor = .recall.opacity(0.18) }
            result += text
            for citation in sentence.citations where message.sources.indices.contains(citation) {
                let source = message.sources[citation]
                var link = AttributedString("\u{00A0}p.\u{00A0}\(source.displayPage)")
                link.link = URL(string: "\(Self.linkScheme)://\(source.id)")
                link.font = .callout
                result += link
            }
            result += AttributedString(" ")
        }
        return result
    }
}

private struct ControlBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: LiveSession
    @State private var question = ""

    var body: some View {
        VStack(spacing: 8) {
            Text(status).font(.callout).foregroundStyle(.secondary).contentTransition(.opacity)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    TextField("Ask a question", text: $question)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .onSubmit(send)
                        .padding(.horizontal, 18)
                        .frame(height: 48)
                        .glassEffect(.regular.interactive(), in: .capsule)
                    if session.isAnswering {
                        Button { session.interrupt() } label: { ControlIcon(title: "Stop", symbol: "stop.fill") }
                            .buttonStyle(.glass)
                            .tint(Color?.none)
                            .help("Stop the answer (⌘.)")
                    }
                    microphone
                }
                .buttonBorderShape(.circle)
            }
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, 32)
        .padding(.bottom, 20)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: session.phase)
    }

    private var microphone: some View {
        let isOn = session.isMicrophoneOn
        let title = isOn ? "Turn Off Microphone" : "Turn On Microphone"
        let button = Button { model.toggleMicrophone() } label: { ControlIcon(title: title, symbol: isOn ? "mic.fill" : "mic") }
        .help(isOn ? "Turn off microphone (⌥⌘M)" : "Turn on microphone (⌥⌘M)")
        return button.buttonStyle(.glassProminent).background {
            if isOn {
                Circle().fill(.recall.opacity(0.25))
                    .scaleEffect(reduceMotion ? 1.15 : 1 + CGFloat(session.inputLevel) * 0.6)
                    .animation(.easeOut(duration: 0.12), value: session.inputLevel)
            }
        }
    }

    private var status: String {
        switch session.phase {
        case .idle: " "
        case .listening: "Listening"
        case .thinking: "Thinking"
        case .speaking: session.isMicrophoneOn ? "Speaking. Talk to interrupt." : "Speaking"
        }
    }

    private func send() {
        session.ask(question)
        question = ""
    }
}

private struct ControlIcon: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly).font(.title3).frame(width: 34, height: 34)
    }
}

struct SetupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 12) {
                RecallMark().foregroundStyle(.recall).frame(width: 72)
                Text("Welcome to Recall").font(.largeTitle.weight(.semibold))
                Text("A tutor that talks with you and teaches from your own books.").foregroundStyle(.secondary)
            }
            GroupBox("Choose who teaches") {
                VStack(spacing: 0) {
                    ForEach(model.providers, id: \.id) { provider in
                        ProviderRow(provider: provider)
                        if provider.id != model.providers.last?.id { Divider() }
                    }
                }
            }
            Text("Your questions and short excerpts from your books are sent to the service you connect. Your voice stays on this Mac.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 460)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProviderRow: View {
    @Environment(AppModel.self) private var model
    let provider: any TutorProvider

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.providerID == provider.id {
                Button("Disconnect") { Task { await model.disconnect() } }
            } else {
                Button("Connect") { Task { await model.connect(provider.id) } }
                    .disabled(model.availability[provider.id]?.isAvailable != true)
            }
        }
        .padding(8)
    }

    private var detail: String {
        switch model.availability[provider.id] {
        case .available: "Uses the \(AppModel.company(for: provider.id)) account you’re signed in with"
        case .unavailable(let reason): reason
        case nil: "Checking…"
        }
    }
}
