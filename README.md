# Recall

A native macOS voice tutor that teaches engineering students from their own textbooks.

Ask a question aloud in English, Hindi or Hinglish. Recall finds the right pages in your PDFs, explains the answer in simple spoken words, and shows the page it came from. You can talk over it, ask follow-ups, and answer the questions it asks back.

> **Early development.** The core conversation works, but there are rough edges. See [PROGRESS.md](PROGRESS.md) for what is done and what isn't.

## What works today

- Spoken and typed questions, with spoken answers
- Page citations that open your PDF with the passage highlighted
- Interrupting an answer by talking or pressing Stop
- Short follow-ups that keep the current topic
- Recovering misheard technical words, or asking "Did you mean…?"
- Teaching through Claude Code or Codex, using the copy you already have installed

Not yet: scanned PDFs, syllabus import, assignments, past papers, flashcards and revision plans. These are in the [plan](PLAN.md).

## Install

1. Download the DMG from [Releases](https://github.com/kuldeepsisodiya/Recall/releases), open it, and drag Recall to Applications.
2. Open Recall. macOS blocks it the first time, because this preview isn't notarised by Apple.
3. Go to System Settings > Privacy & Security, scroll down, and click **Open Anyway** next to Recall. You only do this once.

If you'd rather not bypass that check, build Recall yourself with the steps below.

## What you need

- An Apple silicon Mac with macOS 26 or later
- [Claude Code](https://code.claude.com) or [Codex](https://github.com/openai/codex), installed and signed in
- PDFs with selectable text
- To build it yourself: Xcode 26 or later (tested with 27.2)

## Build and run

```bash
git clone https://github.com/kuldeepsisodiya/Recall.git
```

```bash
cd Recall && scripts/fetch-onnxruntime.sh
```

Optional: download the natural voice, about 380 MB. Without it, Recall uses the Mac's built-in voice.

```bash
scripts/fetch-voice.sh
```

Then open `Recall.xcodeproj` in Xcode and press Run, or build from Terminal:

```bash
xcodebuild -project Recall.xcodeproj -scheme Recall -derivedDataPath build build && open build/Build/Products/Debug/Recall.app
```

In Recall, connect your AI, add a PDF or a folder of PDFs, and ask a question. macOS downloads its speech recognition files the first time you use the microphone.

## Your privacy

- Your books are indexed on your Mac. Speech recognition and the voice also run on your Mac.
- To answer a question, Recall sends your AI provider the question, the matching passages and, for spoken questions, up to 80 common words from your books.
- Recall starts your own Claude Code or Codex with their tools switched off, and never reads your login. Codex still reports a few built-in tools, so its file access is also set to read-only.
- Recall has no analytics.

Your use of Claude Code or Codex is covered by their terms and counts towards your plan. Check those terms before building a product on top of Recall.

## Run the tests

```bash
cd RecallKit && swift build --build-tests && swift test --skip-build
```

## What's in this repository

| Folder | Contents |
|---|---|
| `App` | The SwiftUI app |
| `RecallKit` | Speech, search, voice and AI provider code, with tests |
| `recall` | A separate tutor skill that runs inside Claude Code and Codex, without the app |
| `recall-dev` | A skill that helps AI agents work on Recall's code |

[ARCHITECTURE.md](ARCHITECTURE.md) explains the design and security choices.

## Contributing

Issues and pull requests are welcome. Please run the tests first, and don't attach textbooks or other copyrighted material.

## Licence

[MIT](LICENSE). The voice model and libraries have their own licences, listed in [THIRD_PARTY.md](THIRD_PARTY.md).
