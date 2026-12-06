#!/usr/bin/env bash
# <xbar.title>Focus Session Tracker</xbar.title>
# <xbar.version>v1.0</xbar.version>
# <xbar.author>Focus Session Tracker</xbar.author>
# <xbar.desc>Calm local-only focus session status and quick actions in the menu bar.</xbar.desc>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideSwiftBar>true</swiftbar.hideSwiftBar>

set -euo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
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

prompt_text() {
  local title="$1"
  local prompt="$2"
  local default_val="${3:-}"
  osascript - "$title" "$prompt" "$default_val" <<'APPLESCRIPT'
on run argv
  set dialogTitle to item 1 of argv
  set dialogPrompt to item 2 of argv
  set defaultText to item 3 of argv
  try
    set resultObj to display dialog dialogPrompt with title dialogTitle default answer defaultText buttons {"Cancel", "OK"} default button "OK"
    return text returned of resultObj
  on error number -128
    return "__CANCELLED__"
  end try
end run
APPLESCRIPT
}

if [[ $# -gt 0 ]]; then
  action="$1"
  shift
  case "$action" in
    start)
      if [[ $# -gt 0 ]]; then
        run_focus start "$@" >/dev/null
      else
        task="$(prompt_text "Start Focus Session" "Optional task label (leave blank for untitled):" "")"
        if [[ "$task" == "__CANCELLED__" ]]; then
          exit 0
        fi
        if [[ -n "$task" ]]; then
          run_focus start "$task" >/dev/null
        else
          run_focus start >/dev/null
        fi
      fi
      exit 0
      ;;
    pause)
      run_focus pause >/dev/null
      exit 0
      ;;
    resume)
      run_focus resume >/dev/null
      exit 0
      ;;
    stop)
      run_focus stop >/dev/null
      exit 0
      ;;
    distract)
      if [[ $# -gt 0 ]]; then
        note="$*"
      else
        now_hm="$(date +%H:%M)"
        note="$(prompt_text "Log Distraction" "Time: ${now_hm}. What pulled your attention away?" "")"
        if [[ "$note" == "__CANCELLED__" || -z "${note// }" ]]; then
          exit 0
        fi
      fi
      run_focus distract "$note" >/dev/null
      exit 0
      ;;
    week)
      run_focus week
      exit 0
      ;;
    *)
      echo "Unknown action: $action" >&2
      exit 2
      ;;
  esac
fi

if ! status_json="$(run_focus status --json 2>/dev/null)"; then
  echo "Focus"
  echo "---"
  echo "Data file could not be read"
  echo "Refresh | refresh=true"
  exit 0
fi

python3 - "$SCRIPT_PATH" "$status_json" <<'PY'
import json
import sys

script_path = sys.argv[1]
data = json.loads(sys.argv[2])

bar = data.get("bar", "Focus")
state = data.get("state", "idle")
session = data.get("session")
today = data.get("today") or {}

print(bar)
print("---")

if session:
    mode = "Paused" if state == "paused" else "Focusing"
    task = session.get("task") or "(no task)"
    start_hm = (session.get("start") or "")[11:16]
    focused = session.get("focused", "0s")
    dcount = session.get("distractions", 0)
    dword = "distraction" if dcount == 1 else "distractions"
    print(f"{mode}: {task}")
    print(f"Started {start_hm} · {focused} · {dcount} {dword}")
    print("---")
    if state == "paused":
        print(f"Resume Session | bash='{script_path}' param1=resume terminal=false refresh=true")
    else:
        print(f"Pause Session | bash='{script_path}' param1=pause terminal=false refresh=true")
    print(f"Log Distraction... | bash='{script_path}' param1=distract terminal=false refresh=true")
    print(f"Stop Session | bash='{script_path}' param1=stop terminal=false refresh=true")
else:
    print("No active session")
    print("---")
    print(f"Start Session... | bash='{script_path}' param1=start terminal=false refresh=true")
    print(f"Log Distraction... | bash='{script_path}' param1=distract terminal=false refresh=true")

print("---")
t_sessions = today.get("sessions", 0)
t_focused = today.get("focused", "0s")
t_dist = today.get("distractions", 0)
if t_sessions == 0 and t_dist == 0:
    print("Today: no completed sessions yet")
else:
    s_word = "session" if t_sessions == 1 else "sessions"
    d_word = "distraction" if t_dist == 1 else "distractions"
    print(f"Today: {t_focused} · {t_sessions} {s_word} · {t_dist} {d_word}")

print(f"Open Weekly Review | bash='{script_path}' param1=week terminal=true")
print("---")
print("Refresh | refresh=true")
PY
