"""Verification tests for the macOS Menu Bar app and developer integrations."""

import json
import os
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

from focus_session_tracker import store, timer
from tests.helpers import Cli, FakeClock, at, temp_data_path

ROOT = Path(__file__).resolve().parent.parent
SWIFT_SRC = ROOT / "macos" / "FocusMenuBar.swift"
PLIST_PATH = ROOT / "macos" / "Info.plist"
SWIFTBAR_SCRIPT = ROOT / "integrations" / "swiftbar" / "focus.1m.sh"
TMUX_SCRIPT = ROOT / "integrations" / "tmux" / "focus-status.sh"
RAYCAST_DIR = ROOT / "integrations" / "raycast"
VSCODE_DIR = ROOT / "integrations" / "vscode"

_COMPILED_SWIFT_BIN = None


def _get_swift_binary():
    global _COMPILED_SWIFT_BIN
    if _COMPILED_SWIFT_BIN and Path(_COMPILED_SWIFT_BIN).exists():
        return _COMPILED_SWIFT_BIN
    assert shutil.which("swiftc"), "swiftc is required to verify macos/FocusMenuBar.swift"
    tmp_dir = Path(tempfile.mkdtemp(prefix="focus-swift-test-"))
    out_bin = tmp_dir / "FocusMenuBar"
    proc = subprocess.run(
        [
            "swiftc",
            "-O",
            "-warnings-as-errors",
            "-framework",
            "AppKit",
            "-framework",
            "Foundation",
            str(SWIFT_SRC),
            "-o",
            str(out_bin),
        ],
        capture_output=True,
        text=True,
    )
    assert proc.returncode == 0, f"swiftc failed:\n{proc.stdout}\n{proc.stderr}"
    assert proc.stderr.strip() == "", f"swiftc emitted warnings:\n{proc.stderr}"
    _COMPILED_SWIFT_BIN = str(out_bin)
    return _COMPILED_SWIFT_BIN


def _run_swift(binary, *args, data_path, now_iso=None):
    cmd = [binary, "--data", str(data_path)]
    if now_iso:
        cmd += ["--now", now_iso]
    cmd += list(args)
    return subprocess.run(cmd, capture_output=True, text=True)


def _script_env(data_path):
    env = os.environ.copy()
    env["FOCUS_DATA_FILE"] = str(data_path)
    env["FOCUS_REPO"] = str(ROOT)
    # Force fallback to repo python module so tests exercise this checkout even if
    # an older `focus` binary happens to be installed globally.
    env.pop("FOCUS_CLI", None)
    env["PYTHONPATH"] = str(ROOT)
    return env


def test_swift_menu_bar_compiles_cleanly_and_plist_is_valid():
    binary = _get_swift_binary()
    assert Path(binary).exists()
    with open(PLIST_PATH, "rb") as fh:
        plist = plistlib.load(fh)
    assert plist["CFBundleExecutable"] == "FocusMenuBar"
    assert plist["LSUIElement"] is True
    assert plist["CFBundleName"] == "Focus Session Tracker"


def test_swift_and_python_json_round_trip_interop():
    binary = _get_swift_binary()
    data_path = temp_data_path()
    clock = FakeClock(at(2026, 11, 2, 9, 0))
    py = Cli(clock, path=data_path)

    # 1. Start in Python CLI, read bar + status-json in Swift
    py.ok("start", "Draft memo")
    res = _run_swift(binary, "--headless", "bar", data_path=data_path, now_iso="2026-11-02T09:24:00+01:00")
    assert res.returncode == 0, res.stderr
    assert res.stdout.strip() == "Focus \u00b7 24m"

    res = _run_swift(binary, "--headless", "status-json", data_path=data_path, now_iso="2026-11-02T09:24:00+01:00")
    assert res.returncode == 0, res.stderr
    swift_status = json.loads(res.stdout)
    assert swift_status["state"] == "focusing"
    assert swift_status["bar"] == "Focus \u00b7 24m"
    assert swift_status["focused_seconds"] == 24 * 60
    assert swift_status["task"] == "Draft memo"

    # 2. Pause in Swift, verify Python sees Paused · 24m
    res = _run_swift(binary, "--headless", "pause", data_path=data_path, now_iso="2026-11-02T09:24:00+01:00")
    assert res.returncode == 0, res.stderr
    clock.set(at(2026, 11, 2, 9, 34))
    assert py.ok("status", "--format", "bar").strip() == "Paused \u00b7 24m"

    # 3. Log distraction, resume, and stop in Swift; verify Python reads all fields cleanly
    res = _run_swift(binary, "--headless", "distract", "email", "ping", data_path=data_path, now_iso="2026-11-02T09:30:00+01:00")
    assert res.returncode == 0, res.stderr
    res = _run_swift(binary, "--headless", "resume", data_path=data_path, now_iso="2026-11-02T09:34:00+01:00")
    assert res.returncode == 0, res.stderr
    res = _run_swift(binary, "--headless", "stop", data_path=data_path, now_iso="2026-11-02T09:44:00+01:00")
    assert res.returncode == 0, res.stderr

    raw = json.loads(Path(data_path).read_text(encoding="utf-8"))
    assert "active" in raw and raw["active"] is None
    assert len(raw["sessions"]) == 1
    assert raw["sessions"][0]["task"] == "Draft memo"

    clock.set(at(2026, 11, 2, 10, 0))
    hist = json.loads(py.ok("history", "--json"))
    assert hist["total"] == 1
    assert hist["sessions"][0]["focused_seconds"] == 34 * 60
    assert hist["sessions"][0]["paused_seconds"] == 10 * 60
    assert hist["sessions"][0]["distractions"][0]["note"] == "email ping"

    # 4. Start an untitled session + standalone distraction in Swift to prove explicit JSON nulls
    res = _run_swift(binary, "--headless", "distract", "doorbell", data_path=data_path, now_iso="2026-11-02T10:05:00+01:00")
    assert res.returncode == 0, res.stderr
    res = _run_swift(binary, "--headless", "start", data_path=data_path, now_iso="2026-11-02T10:10:00+01:00")
    assert res.returncode == 0, res.stderr

    loaded = store.load(data_path)
    assert loaded["active"]["id"] == 2
    assert loaded["active"]["task"] is None
    assert loaded["active"]["end"] is None
    assert loaded["distractions"][-1]["session_id"] is None

    # Stop in Python, verify Swift weekly & today reports read it cleanly
    clock.set(at(2026, 11, 2, 10, 30))
    py.ok("stop")
    today_res = _run_swift(binary, "--headless", "today", data_path=data_path, now_iso="2026-11-02T11:00:00+01:00")
    assert today_res.returncode == 0, today_res.stderr
    assert "Draft memo" in today_res.stdout
    assert "doorbell" in today_res.stdout

    week_res = _run_swift(binary, "--headless", "week", data_path=data_path, now_iso="2026-11-02T11:00:00+01:00")
    assert week_res.returncode == 0, week_res.stderr
    assert "54m across 2 sessions" in week_res.stdout
    assert "Distractions    2" in week_res.stdout


def test_swift_corrupt_json_leaves_file_untouched():
    binary = _get_swift_binary()
    data_path = Path(temp_data_path())
    data_path.parent.mkdir(parents=True, exist_ok=True)
    data_path.write_text("{broken", encoding="utf-8")

    res = _run_swift(binary, "--headless", "start", "Test", data_path=data_path)
    assert res.returncode == 1
    assert "not valid JSON" in res.stderr
    assert data_path.read_text(encoding="utf-8") == "{broken"


def test_shell_scripts_syntax_executable_and_headers():
    scripts = [
        ROOT / "macos" / "build.sh",
        SWIFTBAR_SCRIPT,
        TMUX_SCRIPT,
        RAYCAST_DIR / "focus-toggle.sh",
        RAYCAST_DIR / "focus-distract.sh",
        RAYCAST_DIR / "focus-status.sh",
    ]
    for script in scripts:
        assert script.exists(), f"missing {script}"
        mode = script.stat().st_mode
        assert mode & stat.S_IXUSR, f"not executable: {script}"
        check = subprocess.run(["bash", "-n", str(script)], capture_output=True, text=True)
        assert check.returncode == 0, f"bash -n failed for {script}:\n{check.stderr}"

    # Verify Raycast script metadata headers
    for name in ("focus-toggle.sh", "focus-distract.sh", "focus-status.sh"):
        text = (RAYCAST_DIR / name).read_text(encoding="utf-8")
        assert "@raycast.schemaVersion 1" in text
        assert "@raycast.title" in text
        assert "@raycast.mode" in text
        assert "@raycast.packageName Focus Session Tracker" in text

    # Verify SwiftBar metadata headers
    sb_text = SWIFTBAR_SCRIPT.read_text(encoding="utf-8")
    assert "<xbar.title>Focus Session Tracker</xbar.title>" in sb_text


def test_swiftbar_plugin_render_and_actions():
    data_path = temp_data_path()
    env = _script_env(data_path)

    # Idle render
    idle = subprocess.run([str(SWIFTBAR_SCRIPT)], capture_output=True, text=True, env=env)
    assert idle.returncode == 0, idle.stderr
    lines = idle.stdout.splitlines()
    assert lines[0] == "Focus"
    assert lines[1] == "---"
    assert any("Start Session..." in line for line in lines)

    # Start via plugin action
    start = subprocess.run([str(SWIFTBAR_SCRIPT), "start", "Deep work"], capture_output=True, text=True, env=env)
    assert start.returncode == 0, start.stderr

    active = subprocess.run([str(SWIFTBAR_SCRIPT)], capture_output=True, text=True, env=env)
    assert active.returncode == 0, active.stderr
    assert active.stdout.splitlines()[0].startswith("Focus \u00b7 ")
    assert "Focusing: Deep work" in active.stdout
    assert "Pause Session" in active.stdout
    assert "Stop Session" in active.stdout

    # Pause via plugin action
    pause = subprocess.run([str(SWIFTBAR_SCRIPT), "pause"], capture_output=True, text=True, env=env)
    assert pause.returncode == 0, pause.stderr
    paused = subprocess.run([str(SWIFTBAR_SCRIPT)], capture_output=True, text=True, env=env)
    assert paused.returncode == 0, paused.stderr
    assert paused.stdout.splitlines()[0].startswith("Paused \u00b7 ")
    assert "Resume Session" in paused.stdout

    # Log distraction + stop via plugin actions
    dist = subprocess.run([str(SWIFTBAR_SCRIPT), "distract", "Slack message"], capture_output=True, text=True, env=env)
    assert dist.returncode == 0, dist.stderr
    stop = subprocess.run([str(SWIFTBAR_SCRIPT), "stop"], capture_output=True, text=True, env=env)
    assert stop.returncode == 0, stop.stderr

    state = store.load(data_path)
    assert state["active"] is None
    assert len(state["sessions"]) == 1
    assert state["distractions"][0]["note"] == "Slack message"


def test_tmux_statusline_script():
    data_path = temp_data_path()
    env = _script_env(data_path)

    # Idle is silent by default, prints "Focus" with --show-idle
    idle = subprocess.run([str(TMUX_SCRIPT)], capture_output=True, text=True, env=env)
    assert idle.returncode == 0 and idle.stdout == ""
    idle_shown = subprocess.run([str(TMUX_SCRIPT), "--show-idle"], capture_output=True, text=True, env=env)
    assert idle_shown.returncode == 0 and idle_shown.stdout.strip() == "Focus"

    # Active session
    subprocess.run(
        [sys.executable, "-m", "focus_session_tracker", "start", "Write spec"],
        check=True,
        env=env,
        capture_output=True,
    )
    active = subprocess.run([str(TMUX_SCRIPT)], capture_output=True, text=True, env=env)
    assert active.returncode == 0 and active.stdout.strip().startswith("Focus \u00b7 ")

    with_task = subprocess.run([str(TMUX_SCRIPT), "--with-task"], capture_output=True, text=True, env=env)
    assert with_task.returncode == 0 and "Write spec" in with_task.stdout

    # Paused session
    subprocess.run(
        [sys.executable, "-m", "focus_session_tracker", "pause"],
        check=True,
        env=env,
        capture_output=True,
    )
    paused = subprocess.run([str(TMUX_SCRIPT)], capture_output=True, text=True, env=env)
    assert paused.returncode == 0 and paused.stdout.strip().startswith("Paused \u00b7 ")


def test_raycast_script_commands():
    data_path = temp_data_path()
    env = _script_env(data_path)

    # Toggle from idle -> starts session
    r1 = subprocess.run([str(RAYCAST_DIR / "focus-toggle.sh"), "API cleanup"], capture_output=True, text=True, env=env)
    assert r1.returncode == 0 and "Started session #1: API cleanup" in r1.stdout

    # Toggle from focusing -> pauses
    r2 = subprocess.run([str(RAYCAST_DIR / "focus-toggle.sh")], capture_output=True, text=True, env=env)
    assert r2.returncode == 0 and "Paused session #1" in r2.stdout

    # Toggle from paused -> resumes
    r3 = subprocess.run([str(RAYCAST_DIR / "focus-toggle.sh")], capture_output=True, text=True, env=env)
    assert r3.returncode == 0 and "Resumed session #1" in r3.stdout

    # Distract
    r4 = subprocess.run([str(RAYCAST_DIR / "focus-distract.sh"), "calendar alert"], capture_output=True, text=True, env=env)
    assert r4.returncode == 0 and "calendar alert" in r4.stdout

    # Status & review
    r5 = subprocess.run([str(RAYCAST_DIR / "focus-status.sh")], capture_output=True, text=True, env=env)
    assert r5.returncode == 0
    assert "Focusing: API cleanup" in r5.stdout
    assert "Week of " in r5.stdout

    state = store.load(data_path)
    assert state["active"]["task"] == "API cleanup"
    assert not timer.is_paused(state["active"])
    assert state["distractions"][0]["note"] == "calendar alert"


def test_vscode_manifest_syntax_and_json_interop():
    pkg = json.loads((VSCODE_DIR / "package.json").read_text(encoding="utf-8"))
    assert pkg["main"] == "./extension.js"
    command_ids = {c["command"] for c in pkg["contributes"]["commands"]}
    assert {
        "focusTracker.toggle",
        "focusTracker.start",
        "focusTracker.distract",
        "focusTracker.stop",
        "focusTracker.menu",
        "focusTracker.weeklyReview",
    }.issubset(command_ids)

    ext_js = VSCODE_DIR / "extension.js"
    assert shutil.which("node"), "node is required to verify integrations/vscode/extension.js"
    syntax = subprocess.run(["node", "--check", str(ext_js)], capture_output=True, text=True)
    assert syntax.returncode == 0, syntax.stderr

    # Verify JS <-> Python JSON interop and mocked VS Code activation
    data_path = temp_data_path()
    node_script = r"""
const assert = require("assert");
const Module = require("module");
const extPath = process.argv[1];
const dataPath = process.argv[2];

// 1. Test pure store/timer interop without vscode
const ext = require(extPath);
const t0 = new Date("2026-11-02T09:00:00Z");
const t1 = new Date("2026-11-02T09:24:00Z");
const t2 = new Date("2026-11-02T09:30:00Z");
const t3 = new Date("2026-11-02T09:40:00Z");

let state = ext.loadState(dataPath);
assert.strictEqual(ext.formatStatusBarText(state.active, t0), "Focus");
ext.startSession(state, t0, "Editor task");
assert.strictEqual(ext.formatStatusBarText(state.active, t1), "Focus \u00b7 24m");
ext.pauseSession(state, t1);
assert.strictEqual(ext.formatStatusBarText(state.active, t2), "Paused \u00b7 24m");
ext.logDistraction(state, t2, "chat ping");
ext.resumeSession(state, t2);
ext.stopSession(state, t3);
ext.saveState(dataPath, state);

assert.deepStrictEqual(ext.recentDistractionNotes(state), ["chat ping"]);

// 2. Test activate() with a minimal mocked vscode module
const registered = new Map();
let createdBar = null;
const fakeVscode = {
  StatusBarAlignment: { Right: 2 },
  MarkdownString: class {
    constructor() { this.value = ""; this.isTrusted = false; }
    appendMarkdown(s) { this.value += s; }
  },
  workspace: {
    getConfiguration: () => ({
      get: (key, fallback) => (key === "dataFile" ? dataPath : fallback),
    }),
  },
  window: {
    createStatusBarItem: () => {
      createdBar = { text: "", tooltip: null, command: "", shown: false, show() { this.shown = true; }, dispose() {} };
      return createdBar;
    },
    createOutputChannel: () => ({ clear() {}, appendLine() {}, show() {}, dispose() {} }),
    showInputBox: async () => "New task",
    showQuickPick: async (items) => items[0],
    showInformationMessage: () => {},
    showErrorMessage: () => {},
    setStatusBarMessage: () => {},
  },
  commands: {
    registerCommand: (id, fn) => { registered.set(id, fn); return { dispose() {} }; },
  },
};

const origLoad = Module._load;
Module._load = function (request, parent, isMain) {
  if (request === "vscode") return fakeVscode;
  return origLoad.apply(this, arguments);
};

const subscriptions = [];
ext.activate({ subscriptions });
assert.ok(createdBar && createdBar.shown, "status bar item must be shown");
assert.strictEqual(createdBar.text, "Focus");
assert.strictEqual(createdBar.command, "focusTracker.toggle");
assert.ok(registered.has("focusTracker.toggle"));
assert.ok(registered.has("focusTracker.distract"));
assert.ok(registered.has("focusTracker.stop"));
for (const sub of subscriptions) {
  if (sub && typeof sub.dispose === "function") sub.dispose();
}
"""
    proc = subprocess.run(["node", "-e", node_script, str(ext_js), str(data_path)], capture_output=True, text=True)
    assert proc.returncode == 0, f"node interop check failed:\n{proc.stdout}\n{proc.stderr}"

    # Verify Python CLI reads the JS-written JSON file cleanly
    loaded = store.load(data_path)
    assert loaded["active"] is None
    assert len(loaded["sessions"]) == 1
    assert loaded["sessions"][0]["task"] == "Editor task"
    assert timer.focused_seconds(loaded["sessions"][0]) == 34 * 60
    assert timer.paused_seconds(loaded["sessions"][0]) == 6 * 60
    assert loaded["distractions"][0]["note"] == "chat ping"
