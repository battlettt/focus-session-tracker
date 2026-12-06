#!/usr/bin/env bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Focus: Start / Pause / Resume
# @raycast.mode compact

# Optional parameters:
# @raycast.packageName Focus Session Tracker
# @raycast.argument1 { "type": "text", "placeholder": "Task label (optional, used when starting)", "optional": true }

# Documentation:
# @raycast.description Start a focus session if idle, pause if focusing, or resume if paused.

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

status_json="$(run_focus status --json)"
state="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["state"])' "$status_json")"

case "$state" in
  idle)
    task="${1:-}"
    if [[ -n "${task// }" ]]; then
      run_focus start "$task"
    else
      run_focus start
    fi
    ;;
  focusing)
    run_focus pause
    ;;
  paused)
    run_focus resume
    ;;
  *)
    echo "Unexpected state: $state" >&2
    exit 1
    ;;
esac
