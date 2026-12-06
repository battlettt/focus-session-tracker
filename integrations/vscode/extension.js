"use strict";

const fs = require("fs");
const os = require("os");
const path = require("path");

const FORMAT_VERSION = 1;

// ---------------------------------------------------------------------------
// Shared JSON Store & Timer Logic (100% compatible with focus_session_tracker)
// ---------------------------------------------------------------------------

function emptyState() {
  return {
    version: FORMAT_VERSION,
    next_id: 1,
    active: null,
    sessions: [],
    distractions: [],
  };
}

function expandHome(filePath) {
  if (!filePath) return filePath;
  if (filePath === "~") return os.homedir();
  if (filePath.startsWith("~/")) {
    return path.join(os.homedir(), filePath.slice(2));
  }
  return filePath;
}

function resolveDataPath(explicitPath, env = process.env) {
  if (explicitPath && explicitPath.trim()) {
    return expandHome(explicitPath.trim());
  }
  if (env.FOCUS_DATA_FILE && env.FOCUS_DATA_FILE.trim()) {
    return expandHome(env.FOCUS_DATA_FILE.trim());
  }
  const base =
    env.XDG_DATA_HOME && env.XDG_DATA_HOME.trim()
      ? expandHome(env.XDG_DATA_HOME.trim())
      : path.join(os.homedir(), ".local", "share");
  return path.join(base, "focus-session-tracker", "sessions.json");
}

function toIsoLocal(date) {
  const pad = (n) => String(n).padStart(2, "0");
  const year = date.getFullYear();
  const month = pad(date.getMonth() + 1);
  const day = pad(date.getDate());
  const hour = pad(date.getHours());
  const minute = pad(date.getMinutes());
  const second = pad(date.getSeconds());
  const offsetMin = -date.getTimezoneOffset();
  const sign = offsetMin >= 0 ? "+" : "-";
  const absOffset = Math.abs(offsetMin);
  const offH = pad(Math.floor(absOffset / 60));
  const offM = pad(absOffset % 60);
  return `${year}-${month}-${day}T${hour}:${minute}:${second}${sign}${offH}:${offM}`;
}

function secondsBetween(startIso, endDate) {
  const startMs = Date.parse(startIso);
  const endMs = endDate instanceof Date ? endDate.getTime() : Date.parse(endDate);
  if (Number.isNaN(startMs) || Number.isNaN(endMs)) return 0;
  return Math.max(0, Math.floor((endMs - startMs) / 1000));
}

function isPaused(session) {
  return Boolean(
    session &&
      Array.isArray(session.pauses) &&
      session.pauses.length > 0 &&
      session.pauses[session.pauses.length - 1].end === null
  );
}

function pausedSeconds(session, now = new Date()) {
  if (!session || !Array.isArray(session.pauses)) return 0;
  let total = 0;
  for (const pause of session.pauses) {
    const endRef = pause.end !== null ? pause.end : session.end !== null ? session.end : now;
    if (endRef) {
      total += secondsBetween(pause.start, endRef);
    }
  }
  return total;
}

function focusedSeconds(session, now = new Date()) {
  if (!session) return 0;
  const endRef = session.end !== null ? session.end : now;
  const elapsed = secondsBetween(session.start, endRef);
  return Math.max(0, elapsed - pausedSeconds(session, now));
}

function formatDuration(seconds) {
  const s = Math.max(0, Math.floor(seconds));
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
}

function formatBarDuration(seconds) {
  const m = Math.floor(Math.max(0, seconds) / 60);
  if (m < 60) return `${m}m`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
}

function formatStatusBarText(session, now = new Date()) {
  if (!session) return "Focus";
  const prefix = isPaused(session) ? "Paused" : "Focus";
  return `${prefix} \u00b7 ${formatBarDuration(focusedSeconds(session, now))}`;
}

function loadState(filePath) {
  if (!fs.existsSync(filePath)) {
    return emptyState();
  }
  const text = fs.readFileSync(filePath, "utf8");
  if (!text.trim()) {
    return emptyState();
  }
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (err) {
    throw new Error(`${filePath} is not valid JSON (${err.message}). It was left untouched.`);
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error(`${filePath} does not contain tracker data. It was left untouched.`);
  }
  const state = Object.assign(emptyState(), parsed);
  if (!Array.isArray(state.sessions) || !Array.isArray(state.distractions)) {
    throw new Error(`${filePath} has an unexpected layout. It was left untouched.`);
  }
  const knownIds = state.sessions.map((s) => s.id);
  if (state.active) knownIds.push(state.active.id);
  const maxNext = knownIds.reduce((acc, id) => Math.max(acc, id + 1), 1);
  state.next_id = Math.max(state.next_id, maxNext);
  return state;
}

function saveState(filePath, state) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const tmpPath = `${filePath}.tmp`;
  fs.writeFileSync(tmpPath, JSON.stringify(state, null, 2) + "\n", "utf8");
  fs.renameSync(tmpPath, filePath);
}

function startSession(state, now, task) {
  if (state.active !== null) {
    const label = state.active.task || "untitled";
    throw new Error(`Session #${state.active.id} (${label}) is already running.`);
  }
  const cleaned = typeof task === "string" ? task.trim() : "";
  const session = {
    id: state.next_id,
    task: cleaned || null,
    start: toIsoLocal(now),
    end: null,
    pauses: [],
  };
  state.next_id += 1;
  state.active = session;
  return session;
}

function pauseSession(state, now) {
  if (!state.active) throw new Error("No active session to pause.");
  if (isPaused(state.active)) throw new Error(`Session #${state.active.id} is already paused.`);
  state.active.pauses.push({ start: toIsoLocal(now), end: null });
  return state.active;
}

function resumeSession(state, now) {
  if (!state.active) throw new Error("No active session to resume.");
  if (!isPaused(state.active)) throw new Error(`Session #${state.active.id} is not paused.`);
  state.active.pauses[state.active.pauses.length - 1].end = toIsoLocal(now);
  return state.active;
}

function stopSession(state, now) {
  if (!state.active) throw new Error("No active session to stop.");
  const session = state.active;
  if (isPaused(session)) {
    session.pauses[session.pauses.length - 1].end = toIsoLocal(now);
  }
  session.end = toIsoLocal(now);
  state.sessions.push(session);
  state.active = null;
  return session;
}

function logDistraction(state, now, note) {
  const cleaned = typeof note === "string" ? note.trim() : "";
  if (!cleaned) throw new Error("A distraction needs a short note.");
  const entry = {
    at: toIsoLocal(now),
    note: cleaned,
    session_id: state.active ? state.active.id : null,
  };
  state.distractions.push(entry);
  return entry;
}

function recentDistractionNotes(state, limit = 8) {
  const seen = new Set();
  const result = [];
  for (let i = state.distractions.length - 1; i >= 0; i -= 1) {
    const raw = (state.distractions[i].note || "").trim();
    const key = raw.toLowerCase();
    if (raw && !seen.has(key)) {
      seen.add(key);
      result.push(raw);
      if (result.length >= limit) break;
    }
  }
  return result;
}

function todayKey(now = new Date()) {
  return toIsoLocal(now).slice(0, 10);
}

function todaySummary(state, now = new Date()) {
  const key = todayKey(now);
  const sessions = state.sessions.filter((s) => (s.start || "").slice(0, 10) === key);
  const distractions = state.distractions.filter((d) => (d.at || "").slice(0, 10) === key);
  const focused = sessions.reduce((acc, s) => acc + focusedSeconds(s), 0);
  return {
    date: key,
    sessions: sessions.length,
    focusedSeconds: focused,
    focused: formatDuration(focused),
    distractions: distractions.length,
  };
}

function formatSimpleWeeklyReview(state, now = new Date()) {
  const dayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const daysSinceMonday = (dayStart.getDay() + 6) % 7;
  const monday = new Date(dayStart);
  monday.setDate(monday.getDate() - daysSinceMonday);
  const sunday = new Date(monday);
  sunday.setDate(sunday.getDate() + 6);

  const mondayKey = todayKey(monday);
  const sundayKey = todayKey(sunday);
  const sessions = state.sessions.filter((s) => {
    const d = (s.start || "").slice(0, 10);
    return d >= mondayKey && d <= sundayKey;
  });
  const distractions = state.distractions.filter((d) => {
    const day = (d.at || "").slice(0, 10);
    return day >= mondayKey && day <= sundayKey;
  });

  const totalFocus = sessions.reduce((acc, s) => acc + focusedSeconds(s), 0);
  const lines = [`Week of ${mondayKey} to ${sundayKey}`, ""];
  if (sessions.length === 0) {
    lines.push("No sessions recorded this week.");
  } else {
    const avg = Math.floor(totalFocus / sessions.length);
    const sWord = sessions.length === 1 ? "session" : "sessions";
    lines.push(`Focused time    ${formatDuration(totalFocus)} across ${sessions.length} ${sWord}`);
    lines.push(`Average session ${formatDuration(avg)}`);
  }
  lines.push(`Distractions    ${distractions.length}`);

  if (sessions.length > 0) {
    lines.push("", "By day");
    for (let offset = 0; offset < 7; offset += 1) {
      const day = new Date(monday);
      day.setDate(day.getDate() + offset);
      const key = todayKey(day);
      const daySessions = sessions.filter((s) => (s.start || "").slice(0, 10) === key);
      const dayDist = distractions.filter((d) => (d.at || "").slice(0, 10) === key).length;
      if (daySessions.length === 0 && dayDist === 0) {
        lines.push(`  ${key}         -`);
      } else {
        const focus = daySessions.length
          ? formatDuration(daySessions.reduce((acc, s) => acc + focusedSeconds(s), 0))
          : "-";
        const sw = daySessions.length === 1 ? "session" : "sessions";
        const dw = dayDist === 1 ? "distraction" : "distractions";
        lines.push(`  ${key}  ${focus.padStart(8)}  ${daySessions.length} ${sw}  ${dayDist} ${dw}`);
      }
    }
  }

  if (distractions.length > 0) {
    const counts = new Map();
    for (const d of distractions) {
      const norm = d.note.toLowerCase().trim().replace(/\s+/g, " ");
      counts.set(norm, (counts.get(norm) || 0) + 1);
    }
    const common = Array.from(counts.entries())
      .sort((a, b) => (b[1] !== a[1] ? b[1] - a[1] : a[0].localeCompare(b[0])))
      .slice(0, 5);
    lines.push("", "Most common distractions");
    for (const [note, count] of common) {
      lines.push(`  ${String(count).padStart(3)}  ${note}`);
    }
  }

  if (state.active) {
    lines.push("", `Session #${state.active.id} is in progress and not included yet.`);
  }
  return lines.join("\n");
}

// ---------------------------------------------------------------------------
// VS Code Extension Activation
// ---------------------------------------------------------------------------

function loadVscode() {
  try {
    return require("vscode");
  } catch {
    return null;
  }
}

function activate(context) {
  const vscode = loadVscode();
  if (!vscode) return;

  const getDataPath = () => {
    const cfg = vscode.workspace.getConfiguration("focusTracker");
    return resolveDataPath(cfg.get("dataFile", ""));
  };

  const getClickCommand = () => {
    const cfg = vscode.workspace.getConfiguration("focusTracker");
    return cfg.get("clickAction", "toggle") === "menu"
      ? "focusTracker.menu"
      : "focusTracker.toggle";
  };

  const statusBarItem = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 100);
  statusBarItem.command = getClickCommand();
  context.subscriptions.push(statusBarItem);

  const outputChannel = vscode.window.createOutputChannel("Focus Session Tracker");
  context.subscriptions.push(outputChannel);

  function refresh() {
    statusBarItem.command = getClickCommand();
    const filePath = getDataPath();
    const now = new Date();
    let state;
    try {
      state = loadState(filePath);
    } catch (err) {
      statusBarItem.text = "Focus";
      statusBarItem.tooltip = `Could not read ${filePath}: ${err.message}`;
      statusBarItem.show();
      return;
    }

    statusBarItem.text = formatStatusBarText(state.active, now);

    const tooltip = new vscode.MarkdownString(undefined, true);
    tooltip.isTrusted = true;
    const today = todaySummary(state, now);

    if (state.active) {
      const mode = isPaused(state.active) ? "Paused" : "Focusing";
      const task = state.active.task || "(no task)";
      const distCount = state.distractions.filter((d) => d.session_id === state.active.id).length;
      const distWord = distCount === 1 ? "distraction" : "distractions";
      tooltip.appendMarkdown(`**${mode}:** ${task}\n\n`);
      tooltip.appendMarkdown(
        `Focused ${formatDuration(focusedSeconds(state.active, now))} \u00b7 ${distCount} ${distWord}\n\n`
      );
      const toggleLabel = isPaused(state.active) ? "Resume" : "Pause";
      tooltip.appendMarkdown(
        `[${toggleLabel}](command:focusTracker.toggle) \u00b7 ` +
          `[Log distraction](command:focusTracker.distract) \u00b7 ` +
          `[Stop](command:focusTracker.stop) \u00b7 ` +
          `[Weekly review](command:focusTracker.weeklyReview)`
      );
    } else {
      tooltip.appendMarkdown("**No active focus session**\n\n");
      tooltip.appendMarkdown(
        `[Start session](command:focusTracker.start) \u00b7 ` +
          `[Log distraction](command:focusTracker.distract) \u00b7 ` +
          `[Weekly review](command:focusTracker.weeklyReview)`
      );
    }

    if (today.sessions > 0 || today.distractions > 0) {
      const sWord = today.sessions === 1 ? "session" : "sessions";
      tooltip.appendMarkdown(
        `\n\nToday: ${today.focused} across ${today.sessions} ${sWord}`
      );
    }

    statusBarItem.tooltip = tooltip;
    statusBarItem.show();
  }

  async function doStart() {
    const filePath = getDataPath();
    let state;
    try {
      state = loadState(filePath);
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
      return;
    }
    if (state.active) {
      vscode.window.showInformationMessage(
        `Session #${state.active.id} is already running. Pause or stop it first.`
      );
      return;
    }
    const task = await vscode.window.showInputBox({
      title: "Start Focus Session",
      prompt: "Optional task label (press Enter to start an untitled session)",
      placeHolder: "e.g. Write project report",
    });
    if (task === undefined) return;
    try {
      const session = startSession(state, new Date(), task);
      saveState(filePath, state);
      refresh();
      vscode.window.setStatusBarMessage(
        `Started focus session #${session.id}: ${session.task || "(no task)"}`,
        3000
      );
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
    }
  }

  async function doToggle() {
    const filePath = getDataPath();
    let state;
    try {
      state = loadState(filePath);
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
      return;
    }
    if (!state.active) {
      await doStart();
      return;
    }
    const now = new Date();
    try {
      if (isPaused(state.active)) {
        resumeSession(state, now);
        saveState(filePath, state);
        vscode.window.setStatusBarMessage("Resumed focus session", 3000);
      } else {
        pauseSession(state, now);
        saveState(filePath, state);
        vscode.window.setStatusBarMessage("Paused focus session", 3000);
      }
      refresh();
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
    }
  }

  async function doDistract() {
    const filePath = getDataPath();
    let state;
    try {
      state = loadState(filePath);
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
      return;
    }

    const recent = recentDistractionNotes(state);
    const items = [
      { label: "$(edit) New distraction note...", kind: "custom" },
      ...recent.map((note) => ({ label: note, description: "recent", kind: "recent" })),
    ];

    let note;
    if (recent.length > 0) {
      const picked = await vscode.window.showQuickPick(items, {
        title: "Log Distraction",
        placeHolder: "Pick a recent distraction or type a new note",
      });
      if (!picked) return;
      if (picked.kind === "recent") {
        note = picked.label;
      }
    }

    if (!note) {
      note = await vscode.window.showInputBox({
        title: "Log Distraction",
        prompt: "What pulled your attention away?",
        placeHolder: "e.g. email notification, Slack, phone",
      });
    }

    if (!note || !note.trim()) return;
    try {
      const entry = logDistraction(state, new Date(), note);
      saveState(filePath, state);
      refresh();
      vscode.window.setStatusBarMessage(`Logged distraction: ${entry.note}`, 3000);
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
    }
  }

  async function doStop() {
    const filePath = getDataPath();
    try {
      const state = loadState(filePath);
      const session = stopSession(state, new Date());
      saveState(filePath, state);
      refresh();
      vscode.window.setStatusBarMessage(
        `Stopped session #${session.id} (${formatDuration(focusedSeconds(session))})`,
        4000
      );
    } catch (err) {
      vscode.window.showInformationMessage(err.message);
    }
  }

  async function doWeeklyReview() {
    const filePath = getDataPath();
    try {
      const state = loadState(filePath);
      const report = formatSimpleWeeklyReview(state, new Date());
      outputChannel.clear();
      outputChannel.appendLine(report);
      outputChannel.show(true);
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
    }
  }

  async function doMenu() {
    const filePath = getDataPath();
    let state;
    try {
      state = loadState(filePath);
    } catch (err) {
      vscode.window.showErrorMessage(err.message);
      return;
    }

    const actions = [];
    if (state.active) {
      actions.push({
        label: isPaused(state.active) ? "Resume Session" : "Pause Session",
        run: doToggle,
      });
      actions.push({ label: "Log Distraction", run: doDistract });
      actions.push({ label: "Stop Session", run: doStop });
    } else {
      actions.push({ label: "Start Session", run: doStart });
      actions.push({ label: "Log Distraction", run: doDistract });
    }
    actions.push({ label: "Show Weekly Review", run: doWeeklyReview });

    const picked = await vscode.window.showQuickPick(actions, {
      title: "Focus Session Tracker",
      placeHolder: formatStatusBarText(state.active, new Date()),
    });
    if (picked) {
      await picked.run();
    }
  }

  context.subscriptions.push(
    vscode.commands.registerCommand("focusTracker.toggle", doToggle),
    vscode.commands.registerCommand("focusTracker.start", doStart),
    vscode.commands.registerCommand("focusTracker.distract", doDistract),
    vscode.commands.registerCommand("focusTracker.stop", doStop),
    vscode.commands.registerCommand("focusTracker.menu", doMenu),
    vscode.commands.registerCommand("focusTracker.weeklyReview", doWeeklyReview)
  );

  refresh();
  const cfg = vscode.workspace.getConfiguration("focusTracker");
  const intervalMs = Math.max(5, Number(cfg.get("refreshIntervalSeconds", 15))) * 1000;
  const handle = setInterval(refresh, intervalMs);
  context.subscriptions.push({ dispose: () => clearInterval(handle) });
}

function deactivate() {}

module.exports = {
  activate,
  deactivate,
  emptyState,
  resolveDataPath,
  toIsoLocal,
  isPaused,
  pausedSeconds,
  focusedSeconds,
  formatDuration,
  formatBarDuration,
  formatStatusBarText,
  loadState,
  saveState,
  startSession,
  pauseSession,
  resumeSession,
  stopSession,
  logDistraction,
  recentDistractionNotes,
  todaySummary,
  formatSimpleWeeklyReview,
};
