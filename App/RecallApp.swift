import SwiftUI

@main
struct RecallApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Recall", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 520)
                .task { await model.start() }
        }
        .defaultSize(width: 1120, height: 740)
        .commands { ConversationCommands(model: model) }

        Settings {
            SettingsView().environment(model)
        }
    }
}

private struct ConversationCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Conversation") { Task { await model.newConversation() } }
                .keyboardShortcut("n")
                .disabled(model.session == nil)
            Button("Choose Textbook Folder…") { model.isChoosingFolder = true }
                .keyboardShortcut("o")
        }
        CommandMenu("Conversation") {
            Button(model.session?.isMicrophoneOn == true ? "Turn Off Microphone" : "Turn On Microphone") { model.toggleMicrophone() }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(model.session == nil)
            Button("Stop Answer") { model.session?.interrupt() }
                .keyboardShortcut(".")
                .disabled(model.session?.isAnswering != true)
        }
    }
}
