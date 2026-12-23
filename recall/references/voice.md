# Voice

Use the agent's own voice features first. This script is an optional extra for agents without them, and runs only on this computer.

- `voice.py check` shows what works here.
- `voice.py speak "<text>"` reads aloud. It removes markup and citations. Hindi must be in Devanagari, because Roman Hindi is mispronounced: write "Sampling का मतलब है…" for the voice even if the chat shows Hinglish.
- `voice.py listen --seconds 20 --terms "delta modulation, quantization"` records and transcribes. The recording is deleted afterwards. Tell the student before recording.
- `voice.py transcribe answer.m4a` handles a file.

If `voice.py` says no speech model is installed, ask before repeating with `--allow-download`. System dictation is a free alternative that needs nothing.

When speaking: short sentences, formulas in words, no lists, one question at a time. If a technical word looks misheard, use the likely term and carry on.
