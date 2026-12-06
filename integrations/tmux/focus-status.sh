#!/usr/bin/env bash
# Calm tmux statusline segment for Focus Session Tracker.
#
# Add to ~/.tmux.conf:
#   set -g status-interval 15
#   set -g status-right '#(/path/to/focus-session-tracker/integrations/tmux/focus-status.sh) %H:%M'
#
# Options (CLI flags or env vars):
#   --show-idle   / FOCUS_TMUX_SHOW_IDLE=1   print "Focus" when no session is active
#   --with-task   / FOCUS_TMUX_SHOW_TASK=1   append a short task label when active

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${FOCUS_REPO:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

SHOW_IDLE="${FOCUS_TMUX_SHOW_IDLE:-0}"
SHOW_TASK="${FOCUS_TMUX_SHOW_TASK:-0}"

for arg in "$@"; do
  case "$arg" in
    --show-idle) SHOW_IDLE=1 ;;
    --with-task) SHOW_TASK=1 ;;
  esac
done

run_focus() {
  if [[ -n "${FOCUS_CLI:-}" ]]; then
    "$FOCUS_CLI" "$@"
  elif command -v focus >/dev/null 2>&1; then
    focus "$@"
  else
    PYTHONPATH="$REPO_ROOT${PYTHONPATH:+:$PYTHONPATH}" python3 -m focus_session_tracker "$@"
  fi
}

status_json="$(run_focus status --json 2>/dev/null)" || exit 0

python3 - "$SHOW_IDLE" "$SHOW_TASK" "$status_json" <<'PY'
import json
import sys

show_idle = sys.argv[1] == "1"
show_task = sys.argv[2] == "1"
data = json.loads(sys.argv[3])

if not data.get("active"):
    if show_idle:
        print(data.get("bar", "Focus"))
    sys.exit(0)

bar = data.get("bar", "Focus")
session = data.get("session") or {}
task = (session.get("task") or "").strip()
if show_task and task:
    if len(task) > 22:
        task = task[:19] + "..."
    print(f"{bar} · {task}")
else:
    print(bar)
PY
