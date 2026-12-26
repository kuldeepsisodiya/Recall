# Recall progress

Updated: 2026-12-23

## Now

- **Milestone:** M0, in progress. An early app exists ahead of M1, as the user asked.
- **Next action:** the listening and echo tests with the user. Then shorten first audio further (log: `First audio after`, subsystem `app.recall.mac`).
- **Blocked on:** nothing for M0. M1 needs the master specification.

## This milestone

- [x] Claude Code and Codex: stream, interrupt, follow up, planted-file isolation
- [x] Speech recognition on synthetic clips; Kokoro, Supertonic and Mac voices compared
- [x] Native Supertonic 3 voice (6 steps), with the Mac voice as fallback
- [x] Textbook index, search, and citations that open the page with the passage marked
- [x] App: typed question, spoken Hinglish answer, Stop, wrong answer corrected
- [ ] Question to first audio: median under 2.5 s. Claude is close at about 2.9 s; Codex alone needs about 4.2 s to its first sentence
- [x] Retrieval: right page in top 5 for 30 of 30 questions on the user's EC504(C) answers PDF (one 47-page file; questions and expected pages written by the developer)
- [ ] Retrieval on a large textbook: "Huffman coding" and QPSK error probability still rank poorly in Proakis
- [x] Microphone in the app with Bluetooth output and the Mac's microphone; talking over an answer stops it
- [ ] Microphone on the Mac's speakers (echo cancellation), wired headphones, and device changes mid-conversation
- [ ] User's listening test (30 sentences) and 40 recorded phrases
- [ ] Full voice loop under 6 GB, measured with the microphone on

## Completed milestones

None yet.

## Checks

| Check | Result | Date |
|---|---|---|
| Package tests | 30 passed | 2026-12-23 |
| App build and launch | Succeeded | 2026-12-23 |
| One spoken sentence | 0.3 to 0.75 s to generate | 2026-12-23 |
| Index 1,170 pages | 4.5 s; search about 15 ms | 2026-12-23 |
| App memory after answers | About 610 MB, plus the agent | 2026-12-23 |
| Typed question to first audio, Claude, in app | 2.1, 2.8, 3.0, 4.0 s (last four, after moving audio setup off the main thread) | 2026-12-23 |
| First sentence of text, Claude, lab | 1.2 to 2.1 s, median 1.6 s (5 questions) | 2026-12-23 |
| First sentence of text, Codex, lab | default model 3.7 to 6.0 s, median 4.2 s; gpt-6.2-sol median 2.9 s; gpt-6-luna median 3.3 s; all vary widely | 2026-12-23 |
| Retrieval, `recall-lab eval`, 30 questions | first result right 26, top five 30 | 2026-12-23 |
| Voice question to first audio, Codex, in app | 4.4 s and 2.8 s | 2026-12-23 |
| Word hints from the PDF for speech recognition | no change on 12 synthetic clips (6 clean, 6 noisy) | 2026-12-23 |
| Misheard terms found by sound alone, `recall-lab heard` | 3 of 6 on new noisy clips; the tutor handles others from the book's word list | 2026-12-23 |
| Misheard questions with Codex | clear sentences answered on the right term, unclear short ones get "Did you mean…?" (the guess can still be the wrong term) | 2026-12-23 |
| Release app from the DMG | opens, listens, answers; quits cleanly at 8 moments and while speaking | 2026-12-26 |

## Decisions

- Recall speaks in simple everyday words, in English and Hindi; the user asked for this (2026-12-23)
- Spoken questions send the tutor up to 80 common words from the books, besides the passages (2026-12-23)
- The user chose to keep Codex as the tutor, knowing Claude starts sooner (2026-12-23)

See `ARCHITECTURE.md` and `recall-dev/references/`.

## Known bugs and limits

- The DMG (`scripts/make-dmg.sh`) is signed ad hoc and not notarised, so macOS asks users to approve it once
- Badly misheard short questions ("What is graduation?" for cavitation) get a question back, often naming the wrong term
- The app can't download the natural voice yet; `scripts/fetch-voice.sh` does it from Terminal
- Page links inside the text fail through accessibility; the source buttons below work
- Scanned pages aren't searchable (OCR is M2)
- Codex still reports command tools, though its file system is read-only
- Speech results so far use synthetic voices, not the student's
- No code-signing identity on this Mac, so builds are ad-hoc signed

## Needs the user

- The Recall master specification, including the R-inspired branding. The current "R" mark is provisional
- About 20 minutes for recordings, the listening test and the microphone test
- Before distribution: confirmation of Anthropic and OpenAI sign-in terms
