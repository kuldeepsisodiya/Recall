# Recall progress

Updated: 2026-12-23

## Now

- **Milestone:** M0, in progress. An early app exists ahead of M1, as the user asked.
- **Next action:** bring question to first audio under a 2.5 s median (log: `First audio after`, subsystem `app.recall.mac`). Measure on an idle Mac before changing code.
- **Blocked on:** nothing for M0. M1 needs the master specification.

## This milestone

- [x] Claude Code and Codex: stream, interrupt, follow up, planted-file isolation
- [x] Speech recognition on synthetic clips; Kokoro, Supertonic and Mac voices compared
- [x] Native Supertonic 3 voice (6 steps), with the Mac voice as fallback
- [x] Textbook index, search, and citations that open the page with the passage marked
- [x] App: typed question, spoken Hinglish answer, Stop, wrong answer corrected
- [ ] Question to first audio: median under 2.5 s
- [ ] Retrieval: right page in top 5 for 90% of 30 questions. "Huffman coding" and QPSK error probability rank poorly
- [ ] Microphone, echo, interruption by voice, and AirPods
- [ ] User's listening test (30 sentences) and 40 recorded phrases
- [ ] Full voice loop under 6 GB, measured with the microphone on

## Completed milestones

None yet.

## Checks

| Check | Result | Date |
|---|---|---|
| Package tests | 26 passed | 2026-12-23 |
| App build and launch | Succeeded | 2026-12-23 |
| One spoken sentence | 0.3 to 0.75 s to generate | 2026-12-23 |
| Index 1,170 pages | 4.5 s; search about 15 ms | 2026-12-23 |
| App memory after answers | About 610 MB, plus the agent | 2026-12-23 |
| Typed question to first audio | 6.9 s first, 3.4 s follow-up, Mac under heavy load | 2026-12-23 |

## Decisions

See `ARCHITECTURE.md` and `recall-dev/references/`.

## Known bugs and limits

- The app can't download the natural voice yet; it was copied into Application Support by hand
- Page links inside the text fail through accessibility; the source buttons below work
- Scanned pages aren't searchable (OCR is M2)
- Codex still reports command tools, though its file system is read-only
- Speech results so far use synthetic voices, not the student's
- No code-signing identity on this Mac, so builds are ad-hoc signed

## Needs the user

- The Recall master specification, including the R-inspired branding. The current "R" mark is provisional
- About 20 minutes for recordings, the listening test and the microphone test
- Before distribution: confirmation of Anthropic and OpenAI sign-in terms
