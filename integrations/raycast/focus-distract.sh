#!/usr/bin/env bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Focus: Log Distraction
# @raycast.mode compact

# Optional parameters:
# @raycast.packageName Focus Session Tracker
# @raycast.argument1 { "type": "text", "placeholder": "What pulled your attention away?" }

# Documentation:
# @raycast.description Log a timestamped distraction without leaving your current window.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${FOCUS_REPO:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

run_focus() {
  if [[ -n "${FOCUS_CLI:-}" ]]; then
    "$FOCUS_CLI" "$@"
  elif command -v focus >/dev/null 2>&1; then
    focus "$@"
  else
    PYTHONPATH="$REPO_ROOT${PYTHONPATH:+:$PYTHONPATH}" python3 -m focus_session_tracker "$@"
  fi
}

note="${1:-}"
if [[ -z "${note// }" ]]; then
  echo "A distraction needs a short note." >&2
  exit 1
fi

run_focus distract "$note"
