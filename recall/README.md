# recall

A personal engineering tutor that runs inside Claude Code and Codex. It teaches from your own books with page citations, in English, Hindi or Hinglish, and remembers your weak topics. It doesn't need the Recall Mac app.

## Install

Needs Python 3.9 or newer. On a Mac nothing else is required. On Linux, install `poppler-utils`; text recognition for scans is Mac only.

```bash
scripts/install.sh
```

This links the folder into `~/.claude/skills` and `~/.codex/skills`. Keep the folder where it is; if you move it, run `scripts/install.sh remove` first and install again from the new place.

Start a new session and call it directly, which always works:

- Claude Code: `/recall teach me delta modulation`
- Codex: `$recall teach me delta modulation`

Mentioning your books ("teach me this from my books") usually starts it too. A bare question such as "what is delta modulation?" may get an ordinary answer without citations.

**Codex:** its sandbox can block saving to `~/.recall`. Approve the request when asked, or add this to `~/.codex/config.toml` with your own user name:

```toml
[sandbox_workspace_write]
writable_roots = ["/Users/you/.recall"]
```

## Update and remove

Edits to this folder apply to new sessions straight away. After changing scripts, run the tests:

```bash
python3 tests/test_recall.py
```

```bash
scripts/install.sh remove
```

Removing keeps your study data. To erase that too, delete `~/.recall`.

## Your data

- `~/.recall/memory.db`: profile, syllabus, mastery, mistakes, flashcards, past questions. Back this up.
- `~/.recall/library.db` and `pages/`: text and pictures taken from your files. Safe to delete; add your folders again to rebuild.

Both are readable only by your user account, and your original files are never changed. The pages the tutor reads for an answer are sent to the AI you're using, like anything else in the chat.
