#!/bin/bash
# Links this folder into Claude Code and Codex, so there is only ever one copy.
# Usage: install.sh [install | status | remove]
set -euo pipefail
skill="$(cd -P "$(dirname "$0")/.." && pwd)"
links=("$HOME/.claude/skills/recall" "${CODEX_HOME:-$HOME/.codex}/skills/recall")
labels=("Claude Code" "Codex")

ours() { [ -L "$1" ] && [ "$(readlink "$1")" = "$skill" ]; }
taken() { [ -e "$1" ] || [ -L "$1" ]; }

case "${1:-install}" in
  install)
    python3 -c 'import sys, sqlite3; sys.version_info >= (3, 9) or sys.exit("Python 3.9 or newer is needed"); sqlite3.connect(":memory:").execute("CREATE VIRTUAL TABLE t USING fts5(x)")'
    # Check every location first, so a conflict never leaves a half-finished install.
    for link in "${links[@]}"; do
      if taken "$link" && ! ours "$link"; then
        echo "Stopped: $link already exists and isn't a link to this folder. Nothing was changed." >&2; exit 1
      fi
    done
    for i in 0 1; do
      if ours "${links[$i]}"; then echo "${labels[$i]}: already installed"; continue; fi
      mkdir -p "$(dirname "${links[$i]}")"
      ln -s "$skill" "${links[$i]}"
      echo "${labels[$i]}: installed at ${links[$i]}"
    done
    echo "Start a new session in each agent to load it." ;;
  status)
    for i in 0 1; do
      if ours "${links[$i]}"; then echo "${labels[$i]}: installed"
      elif taken "${links[$i]}"; then echo "${labels[$i]}: ${links[$i]} is something else"
      else echo "${labels[$i]}: not installed"; fi
    done ;;
  remove)
    for i in 0 1; do
      if ours "${links[$i]}"; then rm "${links[$i]}"; echo "${labels[$i]}: removed"
      else echo "${labels[$i]}: nothing to remove"; fi
    done
    echo "Study data in ~/.recall and the skill folder were kept." ;;
  *) echo "Usage: install.sh [install | status | remove]" >&2; exit 2 ;;
esac
