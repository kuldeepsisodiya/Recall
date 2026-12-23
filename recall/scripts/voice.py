#!/usr/bin/env python3
"""Optional local voice, for agents without their own. Uses only tools already on the computer."""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from store import fail  # noqa: E402

DEVANAGARI = re.compile(r"[\u0900-\u097F]")
VOICES = {"hi": ["Lekha"], "en": ["Tara", "Aman", "Rishi", "Samantha"]}


def speakable(text):
    """Drop markup and citations that sound wrong when read aloud."""
    text = re.sub(r"```.*?```", " ", text, flags=re.S)
    text = re.sub(r"\$\$?.*?\$\$?", " ", text, flags=re.S)
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"[\[(][^\])]*\bp\. ?\d+[^\])]*\)?[\])]", "", text)
    text = re.sub(r"(?m)^\s*(#+|[-*•]|\d+\.)\s+", "", text)
    text = re.sub(r"[*_`#|>]", "", text)
    return re.sub(r"\s+", " ", text).strip()


def pick_voice(language):
    listing = subprocess.run(["say", "-v", "?"], capture_output=True, text=True).stdout
    return next((v for v in VOICES[language] if re.search(rf"(?m)^{v}\b", listing)), None)


def speak(args):
    text = speakable(sys.stdin.read() if args.text == "-" else args.text)
    if not text:
        fail("nothing to say")
    language = args.lang or ("hi" if DEVANAGARI.search(text) else "en")
    if shutil.which("say"):
        voice = pick_voice(language)
        if language == "hi" and not voice:
            fail("no Hindi voice. Add one in System Settings > Accessibility > Spoken Content")
        command = ["say"] + (["-v", voice] if voice else []) + ["-r", str(args.rate)]
        if args.out:
            command += ["-o", args.out]
        # "--" and stdin keep the text from being read as options.
        subprocess.run(command, input=text, text=True, check=True)
    elif shutil.which("espeak-ng"):
        command = ["espeak-ng", "-v", language, "-s", str(args.rate)] + (["-w", args.out] if args.out else [])
        subprocess.run(command, input=text, text=True, check=True)
    else:
        fail("no local voice found (needs macOS, or espeak-ng)")


def models():
    folder = Path(os.environ.get("XDG_CACHE_HOME", "~/.cache")).expanduser() / "whisper"
    return sorted(p.stem for p in folder.glob("*.pt"))


def recogniser(model, allow_download):
    if not shutil.which("whisper"):
        fail("local speech recognition needs the free 'whisper' command. Use the agent's own voice input "
             "or system dictation instead, or ask the student before installing it")
    ready = models()
    if model in ready or allow_download:
        return model
    if not model and ready:
        return max((m for m in ready if not m.endswith(".en")), default=ready[0],
                   key=lambda m: ["tiny", "base", "small", "medium"].index(m) if m in ("tiny", "base", "small", "medium") else 9)
    fail("no speech model on this computer. Ask the student first, then repeat with "
         "--model small --allow-download (about 460 MB, once)")


def transcribe_file(path, args):
    model = recogniser(args.model, args.allow_download)
    with tempfile.TemporaryDirectory() as folder:
        command = ["whisper", str(path), "--model", model, "--output_format", "txt", "--output_dir", folder,
                   "--fp16", "False", "--verbose", "False"]
        if args.lang:
            command += ["--language", args.lang]
        if args.terms:
            command += ["--initial_prompt", args.terms]
        result = subprocess.run(command, capture_output=True, text=True)
        output = list(Path(folder).glob("*.txt"))
        if result.returncode or not output:
            fail("transcription failed: " + result.stderr.strip()[-200:])
        print(output[0].read_text("utf-8").strip() or "(no speech heard)")


def transcribe(args):
    path = Path(args.file).expanduser()
    if not path.is_file():
        fail(f"not found: {path}")
    transcribe_file(path, args)


def listen(args):
    recogniser(args.model, args.allow_download)
    if sys.platform != "darwin" or not shutil.which("ffmpeg"):
        fail("recording needs macOS with ffmpeg. Use the agent's voice input or system dictation instead")
    with tempfile.TemporaryDirectory() as folder:  # the recording is deleted afterwards
        clip = Path(folder) / "answer.wav"
        print(f"Listening for {args.seconds} seconds…", file=sys.stderr, flush=True)
        result = subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "avfoundation", "-i", ":default", "-t",
                                 str(args.seconds), "-ar", "16000", "-ac", "1", str(clip)],
                                capture_output=True, text=True)
        if result.returncode or not clip.exists():
            fail("could not record. Allow microphone access for this app in System Settings > Privacy. "
                 + result.stderr.strip()[-160:])
        transcribe_file(clip, args)


def check(args):
    speaker = "say" if shutil.which("say") else "espeak-ng" if shutil.which("espeak-ng") else None
    print("Speaking: " + (speaker or "not available"))
    if speaker == "say":
        print(f"  English voice: {pick_voice('en') or 'system default'}; Hindi voice: {pick_voice('hi') or 'missing'}")
    print("Speech recognition: " + ("whisper" if shutil.which("whisper") else "not available")
          + f"; models on this computer: {', '.join(models()) or 'none'}")
    print("Recording: " + ("ffmpeg" if shutil.which("ffmpeg") and sys.platform == "darwin" else "not available"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("check", help="what works on this computer")
    p.set_defaults(action=check)
    p = sub.add_parser("speak", help="read text aloud")
    p.add_argument("text", help="text, or - for standard input")
    p.add_argument("--lang", choices=["en", "hi"])
    p.add_argument("--rate", type=int, default=170)
    p.add_argument("--out", help="save to a sound file instead")
    p.set_defaults(action=speak)
    for name, action in (("listen", listen), ("transcribe", transcribe)):
        p = sub.add_parser(name, help="record and transcribe" if name == "listen" else "transcribe a sound file")
        if name == "listen":
            p.add_argument("--seconds", type=int, default=20)
        else:
            p.add_argument("file")
        p.add_argument("--lang", choices=["en", "hi"])
        p.add_argument("--terms", help="technical words to expect")
        p.add_argument("--model")
        p.add_argument("--allow-download", action="store_true")
        p.set_defaults(action=action)
    args = parser.parse_args()
    args.action(args)


if __name__ == "__main__":
    main()
