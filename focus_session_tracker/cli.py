"""Command line interface: parses arguments, loads/saves the store, prints reports."""

import argparse
import json
import sys
from datetime import date, timedelta

from . import __version__, reports, store, timer
from .reports import format_duration, plural


def _add_json_flag(parser):
    parser.add_argument(
        "--json",
        dest="json_sub",
        action="store_true",
        default=False,
        help="output machine-readable JSON",
    )


def build_parser():
    parser = argparse.ArgumentParser(
        prog="focus",
        description="Local-only focus session tracker. Data stays on this machine.",
    )
    parser.add_argument("--data", metavar="PATH",
                        help=f"data file to use (default: ${store.ENV_VAR} or "
                             "~/.local/share/focus-session-tracker/sessions.json)")
    parser.add_argument("--json", action="store_true", default=False,
                        help="output machine-readable JSON")
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    sub = parser.add_subparsers(dest="command", metavar="command")

    p = sub.add_parser("start", help="start a focus session")
    p.add_argument("task", nargs="*", help="optional task label")
    _add_json_flag(p)

    for name, help_text in (
        ("stop", "stop the active session and record it"),
        ("pause", "pause the active session (paused time is not counted)"),
        ("resume", "resume a paused session"),
        ("cancel", "discard the active session without recording it"),
    ):
        _add_json_flag(sub.add_parser(name, help=help_text))

    p = sub.add_parser("distract", help="log a distraction with a short note")
    p.add_argument("note", nargs="+", help="what pulled your attention away")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--session", type=int, metavar="ID", help="attach to session ID")
    group.add_argument("--last", action="store_true", help="attach to the most recent finished session")
    _add_json_flag(p)

    p = sub.add_parser("status", help="show the active session")
    p.add_argument("--format", choices=("text", "bar", "json"), default="text",
                   help="output format (default: text)")
    _add_json_flag(p)

    p = sub.add_parser("history", help="list past sessions")
    p.add_argument("--days", type=int, metavar="N", help="only the last N days (including today)")
    p.add_argument("--since", type=parse_date, metavar="YYYY-MM-DD", help="only sessions on or after this date")
    p.add_argument("--until", type=parse_date, metavar="YYYY-MM-DD", help="only sessions on or before this date")
    p.add_argument("--task", metavar="TEXT", help="only sessions whose task contains TEXT")
    p.add_argument("--limit", type=int, default=20, metavar="N", help="show the N most recent (default 20)")
    p.add_argument("--all", action="store_true", help="show every matching session")
    p.add_argument("--details", action="store_true", help="also show distraction notes and paused time")
    _add_json_flag(p)

    p = sub.add_parser("week", help="weekly review")
    p.add_argument("date", nargs="?", type=parse_date, metavar="YYYY-MM-DD",
                   help="any day in the week to review (default: this week)")
    p.add_argument("--previous", type=int, default=0, metavar="N",
                   help="go back N weeks (e.g. --previous 1 for last week)")
    _add_json_flag(p)
    return parser


def parse_date(text):
    try:
        return date.fromisoformat(text)
    except ValueError:
        raise argparse.ArgumentTypeError(f"expected a date like 2026-11-02, got {text!r}")


def _label(session):
    return session["task"] or "(no task)"


def cmd_start(state, args, now):
    session = timer.start_session(state, now, " ".join(args.task))
    text = f"Started session #{session['id']}: {_label(session)} at {now:%H:%M}"
    payload = {"ok": True, "command": "start", "session": session}
    return text, payload


def cmd_stop(state, args, now):
    session = timer.stop_session(state, now)
    focused = timer.focused_seconds(session)
    paused = timer.paused_seconds(session)
    count = len(timer.distractions_for(state, session["id"]))
    line = (f"Stopped session #{session['id']}: {_label(session)}\n"
            f"  Focused {format_duration(focused)}")
    if paused:
        line += f", paused {format_duration(paused)}"
    text = line + f", {plural(count, 'distraction')}"
    payload = {
        "ok": True,
        "command": "stop",
        "session": session,
        "focused_seconds": focused,
        "focused": format_duration(focused),
        "paused_seconds": paused,
        "paused": format_duration(paused),
        "distractions": count,
    }
    return text, payload


def cmd_pause(state, args, now):
    session = timer.pause_session(state, now)
    focused = timer.focused_seconds(session, now)
    text = (f"Paused session #{session['id']} at {now:%H:%M} "
            f"(focused {format_duration(focused)} so far)")
    payload = {
        "ok": True,
        "command": "pause",
        "session": session,
        "focused_seconds": focused,
        "focused": format_duration(focused),
    }
    return text, payload


def cmd_resume(state, args, now):
    session = timer.resume_session(state, now)
    pause = session["pauses"][-1]
    length = timer.seconds_between(timer.from_iso(pause["start"]), now)
    text = f"Resumed session #{session['id']} after a {format_duration(length)} pause"
    payload = {
        "ok": True,
        "command": "resume",
        "session": session,
        "pause_seconds": length,
        "pause": format_duration(length),
    }
    return text, payload


def cmd_cancel(state, args, now):
    session = timer.cancel_session(state)
    text = f"Discarded session #{session['id']}: {_label(session)} (not recorded)"
    payload = {"ok": True, "command": "cancel", "session": session}
    return text, payload


def cmd_distract(state, args, now):
    d = timer.log_distraction(state, now, " ".join(args.note),
                              session_id=args.session, attach_last=args.last)
    where = f"session #{d['session_id']}" if d["session_id"] else "no session"
    text = f"Logged distraction at {now:%H:%M} ({where}): {d['note']}"
    payload = {"ok": True, "command": "distract", "distraction": d}
    return text, payload


def _status_payload(state, now):
    session = timer.active_session(state)
    today = reports.day_summary(state, now.date())
    bar = reports.format_status_bar(session, now)
    if session is None:
        return {
            "state": "idle",
            "active": False,
            "paused": False,
            "bar": bar,
            "session": None,
            "focused_seconds": 0,
            "focused": format_duration(0),
            "paused_seconds": 0,
            "paused_duration": format_duration(0),
            "distractions": 0,
            "today": today,
        }
    paused_flag = timer.is_paused(session)
    focused = timer.focused_seconds(session, now)
    paused = timer.paused_seconds(session, now)
    notes = timer.distractions_for(state, session["id"])
    return {
        "state": "paused" if paused_flag else "focusing",
        "active": True,
        "paused": paused_flag,
        "bar": bar,
        "session": {
            "id": session["id"],
            "task": session["task"],
            "start": session["start"],
            "end": session["end"],
            "pauses": session["pauses"],
            "focused_seconds": focused,
            "focused": format_duration(focused),
            "paused_seconds": paused,
            "paused": format_duration(paused),
            "distractions": len(notes),
            "distraction_notes": notes,
        },
        "focused_seconds": focused,
        "focused": format_duration(focused),
        "paused_seconds": paused,
        "paused_duration": format_duration(paused),
        "distractions": len(notes),
        "today": today,
    }


def cmd_status(state, args, now):
    session = timer.active_session(state)
    payload = _status_payload(state, now)
    if args.format == "bar":
        return payload["bar"], payload
    if session is None:
        text = "No active session. Start one with: focus start [task]"
        return text, payload
    start = timer.from_iso(session["start"])
    mode = "Paused" if timer.is_paused(session) else "Focusing"
    lines = [
        f"{mode}: {_label(session)} (session #{session['id']})",
        f"  Started {start:%H:%M}, focused {format_duration(timer.focused_seconds(session, now))}",
    ]
    paused = timer.paused_seconds(session, now)
    if paused:
        lines.append(f"  Paused {format_duration(paused)} in total")
    notes = timer.distractions_for(state, session["id"])
    lines.append(f"  {plural(len(notes), 'distraction')} logged")
    return "\n".join(lines), payload


def cmd_history(state, args, now):
    since = args.since
    if args.days is not None:
        if args.days < 1:
            raise timer.TimerError("--days needs a number of 1 or more.")
        days_since = now.date() - timedelta(days=args.days - 1)
        since = max(since, days_since) if since else days_since
    if args.limit < 1 and not args.all:
        raise timer.TimerError("--limit needs a number of 1 or more.")
    limit = None if args.all else args.limit
    rows, total = reports.history_rows(state, since=since, until=args.until,
                                       task=args.task, limit=limit)
    active = timer.active_session(state)
    text = reports.format_history(rows, total, len(state["sessions"]), details=args.details,
                                  active=active)
    payload = {
        "total": total,
        "recorded": len(state["sessions"]),
        "active": active,
        "sessions": [
            {
                "id": r["id"],
                "date": r["date"].isoformat(),
                "start": timer.to_iso(r["start"]),
                "task": r["task"],
                "focused_seconds": r["focused"],
                "focused": format_duration(r["focused"]),
                "paused_seconds": r["paused"],
                "paused": format_duration(r["paused"]),
                "distractions": r["distractions"],
            }
            for r in rows
        ],
    }
    return text, payload


def cmd_week(state, args, now):
    day = args.date or now.date()
    day -= timedelta(weeks=args.previous)
    summary = reports.weekly_summary(state, day)
    active = timer.active_session(state)
    text = reports.format_week(summary, active=active)
    payload = {
        "monday": summary["monday"].isoformat(),
        "sunday": summary["sunday"].isoformat(),
        "focused_seconds": summary["focused"],
        "focused": format_duration(summary["focused"]),
        "sessions": summary["sessions"],
        "average_seconds": summary["average"],
        "average": format_duration(summary["average"]),
        "distractions": summary["distractions"],
        "days": [
            {
                "date": d["date"].isoformat(),
                "focused_seconds": d["focused"],
                "focused": format_duration(d["focused"]) if d["sessions"] else None,
                "sessions": d["sessions"],
                "distractions": d["distractions"],
            }
            for d in summary["days"]
        ],
        "common": [{"note": note, "count": count} for note, count in summary["common"]],
        "blocks": [
            {
                "name": b["name"],
                "hours": b["hours"],
                "focused_seconds": b["focused"],
                "focused": format_duration(b["focused"]),
                "sessions": b["sessions"],
                "average_seconds": b["average"],
                "average": format_duration(b["average"]),
                "distractions": b["distractions"],
                "per_hour": round(b["per_hour"], 2) if b["per_hour"] is not None else None,
            }
            for b in summary["blocks"]
        ],
        "patterns": reports.focus_patterns(summary),
        "active": active,
    }
    return text, payload


COMMANDS = {
    "start": (cmd_start, True),
    "stop": (cmd_stop, True),
    "pause": (cmd_pause, True),
    "resume": (cmd_resume, True),
    "cancel": (cmd_cancel, True),
    "distract": (cmd_distract, True),
    "status": (cmd_status, False),
    "history": (cmd_history, False),
    "week": (cmd_week, False),
}


def main(argv=None, clock=timer.system_clock, out=None, err=None, env=None):
    """Run one command. Returns the exit code. `clock` is injectable for tests."""
    out = out or sys.stdout
    err = err or sys.stderr
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.command is None:
        parser.print_help(out)
        return 0
    as_json = bool(args.json or getattr(args, "json_sub", False) or getattr(args, "format", None) == "json")
    path = args.data or store.default_path(env)
    handler, writes = COMMANDS[args.command]
    try:
        state = store.load(path)
        message, payload = handler(state, args, clock())
        if writes:
            store.save(path, state)
    except (timer.TimerError, store.StoreError) as exc:
        if as_json:
            print(json.dumps({"ok": False, "error": str(exc)}), file=err)
        else:
            print(exc, file=err)
        return 1
    if as_json:
        print(json.dumps(payload, indent=2), file=out)
    else:
        print(message, file=out)
    return 0
