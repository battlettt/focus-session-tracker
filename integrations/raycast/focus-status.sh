#!/usr/bin/env bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Focus: Status & Review
# @raycast.mode fullOutput

# Optional parameters:
# @raycast.packageName Focus Session Tracker

# Documentation:
# @raycast.description Show the active focus session, today's sessions, and the weekly review.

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

run_focus status
echo ""
run_focus week
