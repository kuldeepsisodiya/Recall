# Progress

**Milestone:** M0 validation, with an early runnable app. Updated 2026-12-23.

## Done
- Claude Code and Codex: streaming, interrupt, memory of the conversation, isolation check
- English, Hindi and Hinglish transcription with Apple's on-device engine
- Native Supertonic 3 voice, with the Mac voice as fallback
- PDF indexing, search, page citations with the passage highlighted
- App: connect AI, choose folder, ask, spoken answer, Stop, follow-up, wrong answer corrected

## Measured (M3, 16 GB)
| Check | Result | Target |
|---|---|---|
| Voice, one sentence | 0.3 to 0.75 s at 6 steps | under 0.5 s |
| Index 1,170 pages | 4.5 s; search about 15 ms | |
| App memory after answers | about 610 MB, plus the agent | under 6 GB |
| Question to first audio | 6.9 s first, 3.4 s follow-up, typed, Mac under heavy load | under 2.5 s |

## Not tested yet
- Microphone in the app, echo, talking over an answer, AirPods (needs a person speaking)
- Voice quality by ear; recognition of the student's own voice (tested on synthetic speech only)
- Retrieval accuracy over 30 questions

## Open issues
- First audio is slower than the target
- Search ranking is weak for some topics, such as QPSK error probability
- Scanned pages aren't searchable (OCR is M2)
- The app can't download the natural voice itself yet; it was copied into Application Support by hand
- Page links inside the text fail through accessibility; the source buttons below work
- No code-signing identity on this Mac, so builds are ad-hoc signed
- Anthropic and OpenAI sign-in terms must be confirmed before distribution

## Blocked on the owner
- **Master specification.** M1 can't start without it. The current "R" mark is provisional until the branding section arrives.
- About 20 minutes for the listening and microphone tests

## Next
1. Get first audio under 2.5 s and measure on an idle Mac
2. Run the microphone and listening tests
3. Evaluate retrieval on 30 questions
