# Recall

Native macOS voice tutor that teaches from the student's own textbooks. Read `PROGRESS.md` first, then only what the task needs: `PLAN.md` (milestones), `ARCHITECTURE.md` (design and security), `SPEC.md` (requirements, once received).

## Commands
- First time: `scripts/fetch-onnxruntime.sh`, then optionally `scripts/fetch-voice.sh` (380 MB)
- Test: `cd RecallKit && swift build --build-tests && swift test --skip-build`
- App: `xcodebuild -project Recall.xcodeproj -scheme Recall -configuration Debug -derivedDataPath build build`
- Release: `scripts/make-dmg.sh` writes `build/Recall-<version>.dmg`
- Engine checks: `RecallKit/.build/debug/recall-lab` (`provider`, `stt`, `voice`, `search`)
- Test the app without touching the real library: `open --env RECALL_SUPPORT=<dir> --env RECALL_FOLDER=<pdf folder> build/Build/Products/Debug/Recall.app` (debug builds only)

## Rules
- macOS 26 target, Swift 6 strict concurrency. Providers, speech recognition and voices stay behind their protocols.
- No fake features, placeholder answers or invented academic data.
- Agents never get tools, files or the student's login. Send only retrieved passages.
- Recall speaks in simple everyday words: no bookish English, no formal Hindi.
- Never log what was said. Liquid Glass is for controls, not reading content.
- Ask before paid services, large downloads, publishing or destructive steps.
- Commit as the repo owner only, with no AI attribution lines.
