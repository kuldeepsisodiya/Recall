# Architecture

`App/` is SwiftUI (AppKit for PDFs). `RecallKit/` holds everything else and never depends on the UI.

| Module | Job |
|---|---|
| RecallCore | Provider protocol, sentence splitter, citation filter |
| RecallProviders | Claude Code (`claude -p` stream-json) and Codex (`app-server`) |
| RecallAudio | Speech protocols, Apple transcription, Mac voice, microphone and playback |
| RecallVoices, CRecallONNX | Supertonic 3 voice through ONNX Runtime |
| RecallLibrary | PDF text, SQLite FTS5 index, passage ranking |
| RecallLive | One conversation: turns, interruption, prompts, citations |

## Conversation
Microphone → Apple `SpeechAnalyzer` → passage search → provider → sentence splitter → citation filter → voice → speaker.

- Every turn has a number. Late text or audio from an old turn is dropped.
- When someone talks over Recall, volume drops at once and stops when words are recognised that aren't its own.
- One audio engine handles input and output so echo cancellation knows what is playing. With Bluetooth headphones it listens on the Mac's microphone to keep headphone quality high.
- The tutor writes Hindi in Devanagari and technical terms in English, because voices mispronounce Roman Hindi.

## Citations
The model sees numbered passages and may cite only `[S1]` style IDs. Recall maps them to pages and drops unknown ones.

## Security
| Risk | Control |
|---|---|
| Agent acts on the Mac | No tools or MCP, empty temporary folder, minimal environment; Codex also read-only with approvals refused |
| Instructions hidden in books | Passages are escaped and labelled as data; the model has no tools to misuse |
| Data leaving the Mac | Only the question and up to 5 passages go to the connected provider; voice and transcription stay local |
| Third-party telemetry | ONNX Runtime pinned to 1.22.0, which has none on macOS. **1.32.0 reports to Microsoft by default.** Check before upgrading |
| Local data | Index file readable only by the user; audio is never saved |

Known gap: Codex still reports having some built-in tools. The planted-file test passed, but Claude Code is the safer default.

## Licences
Supertonic 3 weights: OpenRAIL-M, commercial use allowed with use restrictions that must be passed on. ONNX Runtime and GRDB: MIT. Kokoro's Hindi needs GPL code, so it isn't used.
