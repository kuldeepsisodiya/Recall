import RecallAudio
import RecallVoices
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("AI", systemImage: "sparkles") { AISettings() }
            Tab("Voice", systemImage: "waveform") { VoiceSettings() }
        }
        .frame(width: 480)
    }
}

private struct AISettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                ForEach(model.providers, id: \.id) { ProviderRow(provider: $0) }
            } footer: {
                Text("Recall sends your questions and short excerpts from your books to the connected service. It can’t open your files or run commands on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshProviders() }
    }
}

private struct VoiceSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Picker("I speak", selection: $model.language) {
                Text("English").tag(SpeechLanguage.english)
                Text("Hindi").tag(SpeechLanguage.hindi)
                Text("Hinglish").tag(SpeechLanguage.hinglish)
            }
            Toggle("Speak answers aloud", isOn: $model.speaksAnswers)
            if model.hasNaturalVoice {
                Picker("Voice", selection: $model.voiceName) {
                    ForEach(SupertonicVoice.voices, id: \.self) { voice in
                        Text("\(voice.hasPrefix("F") ? "Female" : "Male") \(voice.dropFirst())").tag(voice)
                    }
                }
                Text("Changing the voice starts a new conversation.").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("The natural voice isn’t installed, so Recall uses your Mac’s voice.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
