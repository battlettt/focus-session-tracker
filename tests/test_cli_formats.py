import json
from pathlib import Path

from tests.helpers import Cli, FakeClock, at


def test_status_format_bar_idle_focusing_paused_and_hours():
    clock = FakeClock(at(2026, 11, 2, 9, 0))
    app = Cli(clock)

    assert app.ok("status", "--format", "bar") == "Focus\n"

    app.ok("start", "Write report")
    assert app.ok("status", "--format", "bar") == "Focus \u00b7 0m\n"

    clock.advance(minutes=24)
    assert app.ok("status", "--format", "bar") == "Focus \u00b7 24m\n"

    app.ok("pause")
    clock.advance(minutes=15)
    # Paused time never increments the calm bar duration.
    assert app.ok("status", "--format", "bar") == "Paused \u00b7 24m\n"

    app.ok("resume")
    clock.advance(minutes=41)
    assert app.ok("status", "--format", "bar") == "Focus \u00b7 1h 05m\n"


def test_status_json_flags_and_fields():
    clock = FakeClock(at(2026, 11, 2, 9, 0))
    app = Cli(clock)

    idle_a = json.loads(app.ok("status", "--json"))
    idle_b = json.loads(app.ok("--json", "status"))
    idle_c = json.loads(app.ok("status", "--format", "json"))
    assert idle_a == idle_b == idle_c
    assert idle_a["state"] == "idle"
    assert idle_a["active"] is False
    assert idle_a["paused"] is False
    assert idle_a["bar"] == "Focus"
    assert idle_a["session"] is None
    assert idle_a["today"] == {
        "date": "2026-11-02",
        "focused_seconds": 0,
        "focused": "0s",
        "sessions": 0,
        "distractions": 0,
    }
    assert not Path(app.path).exists()

    app.ok("start", "Deep work")
    clock.advance(minutes=24)
    app.ok("distract", "email")

    focusing = json.loads(app.ok("status", "--json"))
    assert focusing["state"] == "focusing"
    assert focusing["active"] is True
    assert focusing["paused"] is False
    assert focusing["bar"] == "Focus \u00b7 24m"
    assert focusing["focused_seconds"] == 24 * 60
    assert focusing["distractions"] == 1
    assert focusing["session"]["task"] == "Deep work"
    assert focusing["session"]["distraction_notes"][0]["note"] == "email"

    app.ok("pause")
    clock.advance(minutes=10)
    paused = json.loads(app.ok("status", "--json"))
    assert paused["state"] == "paused"
    assert paused["active"] is True
    assert paused["paused"] is True
    assert paused["bar"] == "Paused \u00b7 24m"
    assert paused["focused_seconds"] == 24 * 60
    assert paused["paused_seconds"] == 10 * 60


def test_json_output_for_lifecycle_commands():
    clock = FakeClock(at(2026, 11, 2, 9, 0))
    app = Cli(clock)

    started = json.loads(app.ok("start", "Draft", "--json"))
    assert started["ok"] is True
    assert started["command"] == "start"
    assert started["session"]["id"] == 1
    assert started["session"]["task"] == "Draft"

    clock.advance(minutes=15)
    paused = json.loads(app.ok("pause", "--json"))
    assert paused["ok"] is True
    assert paused["command"] == "pause"
    assert paused["focused_seconds"] == 15 * 60

    clock.advance(minutes=5)
    resumed = json.loads(app.ok("resume", "--json"))
    assert resumed["ok"] is True
    assert resumed["command"] == "resume"
    assert resumed["pause_seconds"] == 5 * 60

    distracted = json.loads(app.ok("distract", "Slack", "--json"))
    assert distracted["ok"] is True
    assert distracted["command"] == "distract"
    assert distracted["distraction"]["note"] == "Slack"
    assert distracted["distraction"]["session_id"] == 1

    clock.advance(minutes=10)
    stopped = json.loads(app.ok("stop", "--json"))
    assert stopped["ok"] is True
    assert stopped["command"] == "stop"
    assert stopped["focused_seconds"] == 25 * 60
    assert stopped["paused_seconds"] == 5 * 60
    assert stopped["distractions"] == 1

    # Cancel also supports --json
    app.ok("start", "Discard me")
    cancelled = json.loads(app.ok("cancel", "--json"))
    assert cancelled["ok"] is True
    assert cancelled["command"] == "cancel"
    assert cancelled["session"]["task"] == "Discard me"


def test_json_output_for_history_and_week():
    clock = FakeClock(at(2026, 11, 2, 9, 0))
    app = Cli(clock)

    app.ok("start", "Write report")
    clock.advance(minutes=30)
    app.ok("distract", "phone")
    app.ok("stop")

    hist = json.loads(app.ok("history", "--json"))
    assert hist["total"] == 1
    assert hist["recorded"] == 1
    assert hist["active"] is None
    assert hist["sessions"][0]["task"] == "Write report"
    assert hist["sessions"][0]["focused_seconds"] == 30 * 60
    assert len(hist["sessions"][0]["distractions"]) == 1

    week = json.loads(app.ok("week", "--json"))
    assert week["monday"] == "2026-11-02"
    assert week["sunday"] == "2026-11-08"
    assert week["sessions"] == 1
    assert week["focused_seconds"] == 30 * 60
    assert week["distractions"] == 1
    assert week["common"] == [{"note": "phone", "count": 1}]
    assert len(week["days"]) == 7
    assert len(week["blocks"]) == 1
    assert len(week["patterns"]) >= 1


def test_json_errors_return_structured_json_on_stderr():
    app = Cli(FakeClock(at(2026, 11, 2, 9, 0)))
    code, out, err = app.run("stop", "--json")
    assert code == 1
    assert out == ""
    payload = json.loads(err)
    assert payload["ok"] is False
    assert "No active session" in payload["error"]
