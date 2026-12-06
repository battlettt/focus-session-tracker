import AppKit
import Foundation

// MARK: - Shared JSON Schema (100% compatible with focus_session_tracker/store.py)

struct PauseSpan: Codable {
    var start: String
    var end: String?

    enum CodingKeys: String, CodingKey {
        case start
        case end
    }

    init(start: String, end: String? = nil) {
        self.start = start
        self.end = end
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(start, forKey: .start)
        if let end = end {
            try container.encode(end, forKey: .end)
        } else {
            try container.encodeNil(forKey: .end)
        }
    }
}

struct FocusSession: Codable {
    var id: Int
    var task: String?
    var start: String
    var end: String?
    var pauses: [PauseSpan]

    enum CodingKeys: String, CodingKey {
        case id
        case task
        case start
        case end
        case pauses
    }

    init(id: Int, task: String?, start: String, end: String? = nil, pauses: [PauseSpan] = []) {
        self.id = id
        self.task = task
        self.start = start
        self.end = end
        self.pauses = pauses
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if let task = task {
            try container.encode(task, forKey: .task)
        } else {
            try container.encodeNil(forKey: .task)
        }
        try container.encode(start, forKey: .start)
        if let end = end {
            try container.encode(end, forKey: .end)
        } else {
            try container.encodeNil(forKey: .end)
        }
        try container.encode(pauses, forKey: .pauses)
    }
}

struct DistractionEntry: Codable {
    var at: String
    var note: String
    var sessionId: Int?

    enum CodingKeys: String, CodingKey {
        case at
        case note
        case sessionId = "session_id"
    }

    init(at: String, note: String, sessionId: Int?) {
        self.at = at
        self.note = note
        self.sessionId = sessionId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(at, forKey: .at)
        try container.encode(note, forKey: .note)
        if let sessionId = sessionId {
            try container.encode(sessionId, forKey: .sessionId)
        } else {
            try container.encodeNil(forKey: .sessionId)
        }
    }
}

struct TrackerState: Codable {
    var version: Int
    var nextId: Int
    var active: FocusSession?
    var sessions: [FocusSession]
    var distractions: [DistractionEntry]

    enum CodingKeys: String, CodingKey {
        case version
        case nextId = "next_id"
        case active
        case sessions
        case distractions
    }

    static func empty() -> TrackerState {
        TrackerState(version: 1, nextId: 1, active: nil, sessions: [], distractions: [])
    }

    init(
        version: Int = 1,
        nextId: Int = 1,
        active: FocusSession? = nil,
        sessions: [FocusSession] = [],
        distractions: [DistractionEntry] = []
    ) {
        self.version = version
        self.nextId = nextId
        self.active = active
        self.sessions = sessions
        self.distractions = distractions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.nextId = try container.decodeIfPresent(Int.self, forKey: .nextId) ?? 1
        self.active = try container.decodeIfPresent(FocusSession.self, forKey: .active)
        self.sessions = try container.decodeIfPresent([FocusSession].self, forKey: .sessions) ?? []
        self.distractions = try container.decodeIfPresent([DistractionEntry].self, forKey: .distractions) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(nextId, forKey: .nextId)
        if let active = active {
            try container.encode(active, forKey: .active)
        } else {
            try container.encodeNil(forKey: .active)
        }
        try container.encode(sessions, forKey: .sessions)
        try container.encode(distractions, forKey: .distractions)
    }
}

enum FocusError: LocalizedError {
    case storeUnreadable(String)
    case invalidState(String)

    var errorDescription: String? {
        switch self {
        case .storeUnreadable(let msg), .invalidState(let msg):
            return msg
        }
    }
}

// MARK: - Timestamp & Duration Helpers

enum FocusClock {
    static func toISO(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let offsetSeconds = timeZone.secondsFromGMT(for: date)
        let sign = offsetSeconds >= 0 ? "+" : "-"
        let absOffset = abs(offsetSeconds)
        let offsetHours = absOffset / 3600
        let offsetMinutes = (absOffset % 3600) / 60
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d%@%02d:%02d",
            comps.year ?? 1970,
            comps.month ?? 1,
            comps.day ?? 1,
            comps.hour ?? 0,
            comps.minute ?? 0,
            comps.second ?? 0,
            sign,
            offsetHours,
            offsetMinutes
        )
    }

    static func fromISO(_ text: String) -> Date? {
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let parsed = standard.date(from: text) {
            return parsed
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractional.date(from: text) {
            return parsed
        }
        return nil
    }

    static func localDateString(_ iso: String) -> String {
        if iso.count >= 10 {
            return String(iso.prefix(10))
        }
        return iso
    }

    static func localTimeHM(_ iso: String) -> String {
        guard let tIndex = iso.firstIndex(of: "T") else { return "00:00" }
        let afterT = iso.index(after: tIndex)
        let rest = iso[afterT...]
        return String(rest.prefix(5))
    }

    static func localHour(_ iso: String) -> Int {
        let hm = localTimeHM(iso)
        return Int(hm.prefix(2)) ?? 0
    }

    static func formatTimeHM(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    static func formatDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE d MMM"
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    static func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    static func dateFromYMD(_ ymd: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter.date(from: ymd)
    }
}

enum FocusFormat {
    static func duration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped < 60 {
            return "\(clamped)s"
        }
        let minutes = clamped / 60
        if minutes < 60 {
            return "\(minutes)m"
        }
        return String(format: "%dh %02dm", minutes / 60, minutes % 60)
    }

    static func barDuration(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 {
            return "\(minutes)m"
        }
        return String(format: "%dh %02dm", minutes / 60, minutes % 60)
    }

    static func statusBarTitle(session: FocusSession?, now: Date) -> String {
        guard let session = session else {
            return "Focus"
        }
        let prefix = FocusTimer.isPaused(session) ? "Paused" : "Focus"
        return "\(prefix) \u{00B7} \(barDuration(FocusTimer.focusedSeconds(session, now: now)))"
    }

    static func plural(_ count: Int, _ word: String) -> String {
        count == 1 ? "\(count) \(word)" : "\(count) \(word)s"
    }

    static func label(_ session: FocusSession) -> String {
        guard let task = session.task, !task.isEmpty else {
            return "(no task)"
        }
        return task
    }
}

// MARK: - Store & Timer Engine

struct FocusStore {
    let url: URL

    static func resolveURL(explicitPath: String? = nil, env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let explicitPath = explicitPath, !explicitPath.isEmpty {
            return URL(fileURLWithPath: (explicitPath as NSString).expandingTildeInPath)
        }
        if let envPath = env["FOCUS_DATA_FILE"], !envPath.isEmpty {
            return URL(fileURLWithPath: (envPath as NSString).expandingTildeInPath)
        }
        let baseDir: String
        if let xdg = env["XDG_DATA_HOME"], !xdg.isEmpty {
            baseDir = (xdg as NSString).expandingTildeInPath
        } else {
            baseDir = (NSHomeDirectory() as NSString).appendingPathComponent(".local/share")
        }
        return URL(fileURLWithPath: baseDir)
            .appendingPathComponent("focus-session-tracker", isDirectory: true)
            .appendingPathComponent("sessions.json")
    }

    func load() throws -> TrackerState {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return TrackerState.empty()
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw FocusError.storeUnreadable("Could not read \(url.path): \(error.localizedDescription)")
        }
        guard let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return TrackerState.empty()
        }
        var state: TrackerState
        do {
            state = try JSONDecoder().decode(TrackerState.self, from: data)
        } catch {
            throw FocusError.storeUnreadable(
                "\(url.path) is not valid JSON (\(error.localizedDescription)). It was left untouched."
            )
        }
        var knownIds = state.sessions.map { $0.id }
        if let active = state.active {
            knownIds.append(active.id)
        }
        let maxNext = knownIds.map { $0 + 1 }.max() ?? 1
        state.nextId = max(state.nextId, maxNext)
        return state
    }

    func save(_ state: TrackerState) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        var encoded = try encoder.encode(state)
        encoded.append(0x0A) // trailing newline

        let tmpURL = parent.appendingPathComponent(url.lastPathComponent + ".tmp")
        try encoded.write(to: tmpURL, options: [])
        if rename(tmpURL.path, url.path) != 0 {
            let err = String(cString: strerror(errno))
            try? fm.removeItem(at: tmpURL)
            throw FocusError.storeUnreadable("Could not save \(url.path): \(err)")
        }
    }
}

enum FocusTimer {
    static func secondsBetween(_ start: Date, _ end: Date) -> Int {
        max(0, Int(end.timeIntervalSince(start)))
    }

    static func isPaused(_ session: FocusSession) -> Bool {
        guard let last = session.pauses.last else { return false }
        return last.end == nil
    }

    static func pausedSeconds(_ session: FocusSession, now: Date? = nil) -> Int {
        var total = 0
        for pause in session.pauses {
            guard let start = FocusClock.fromISO(pause.start) else { continue }
            let endDate: Date?
            if let endText = pause.end {
                endDate = FocusClock.fromISO(endText)
            } else if let sessionEnd = session.end {
                endDate = FocusClock.fromISO(sessionEnd)
            } else {
                endDate = now
            }
            if let endDate = endDate {
                total += secondsBetween(start, endDate)
            }
        }
        return total
    }

    static func elapsedSeconds(_ session: FocusSession, now: Date? = nil) -> Int {
        guard let start = FocusClock.fromISO(session.start) else { return 0 }
        let endDate: Date?
        if let endText = session.end {
            endDate = FocusClock.fromISO(endText)
        } else {
            endDate = now
        }
        guard let end = endDate else { return 0 }
        return secondsBetween(start, end)
    }

    static func focusedSeconds(_ session: FocusSession, now: Date? = nil) -> Int {
        max(0, elapsedSeconds(session, now: now) - pausedSeconds(session, now: now))
    }

    static func distractionsFor(_ state: TrackerState, sessionId: Int) -> [DistractionEntry] {
        state.distractions.filter { $0.sessionId == sessionId }
    }

    @discardableResult
    static func startSession(_ state: inout TrackerState, now: Date, task: String?) throws -> FocusSession {
        if let active = state.active {
            let label = active.task ?? "untitled"
            throw FocusError.invalidState(
                "Session #\(active.id) (\(label)) is already running. Stop it first."
            )
        }
        let cleaned = task?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTask = (cleaned?.isEmpty == false) ? cleaned : nil
        let session = FocusSession(
            id: state.nextId,
            task: normalizedTask,
            start: FocusClock.toISO(now),
            end: nil,
            pauses: []
        )
        state.nextId += 1
        state.active = session
        return session
    }

    @discardableResult
    static func pauseSession(_ state: inout TrackerState, now: Date) throws -> FocusSession {
        guard var session = state.active else {
            throw FocusError.invalidState("No active session to pause.")
        }
        if isPaused(session) {
            throw FocusError.invalidState("Session #\(session.id) is already paused.")
        }
        session.pauses.append(PauseSpan(start: FocusClock.toISO(now), end: nil))
        state.active = session
        return session
    }

    @discardableResult
    static func resumeSession(_ state: inout TrackerState, now: Date) throws -> FocusSession {
        guard var session = state.active else {
            throw FocusError.invalidState("No active session to resume.")
        }
        guard isPaused(session), !session.pauses.isEmpty else {
            throw FocusError.invalidState("Session #\(session.id) is not paused.")
        }
        session.pauses[session.pauses.count - 1].end = FocusClock.toISO(now)
        state.active = session
        return session
    }

    @discardableResult
    static func stopSession(_ state: inout TrackerState, now: Date) throws -> FocusSession {
        guard var session = state.active else {
            throw FocusError.invalidState("No active session to stop.")
        }
        if isPaused(session), !session.pauses.isEmpty {
            session.pauses[session.pauses.count - 1].end = FocusClock.toISO(now)
        }
        session.end = FocusClock.toISO(now)
        state.sessions.append(session)
        state.active = nil
        return session
    }

    @discardableResult
    static func logDistraction(_ state: inout TrackerState, now: Date, note: String) throws -> DistractionEntry {
        let cleaned = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw FocusError.invalidState("A distraction needs a short note.")
        }
        let entry = DistractionEntry(
            at: FocusClock.toISO(now),
            note: cleaned,
            sessionId: state.active?.id
        )
        state.distractions.append(entry)
        return entry
    }
}

// MARK: - Reports (Calm, Neutral, Zero-Guilt)

enum FocusReports {
    private static let timeBlocks: [(name: String, first: Int, end: Int)] = [
        ("Morning", 5, 12),
        ("Afternoon", 12, 17),
        ("Evening", 17, 22),
        ("Night", 22, 5),
    ]

    private static func blockName(forHour hour: Int) -> String {
        for block in timeBlocks {
            if block.first < block.end && hour >= block.first && hour < block.end {
                return block.name
            }
            if block.first > block.end && (hour >= block.first || hour < block.end) {
                return block.name
            }
        }
        return "Night"
    }

    static func todaySummaryLine(_ state: TrackerState, now: Date) -> String {
        let todayKey = FocusClock.isoDate(now)
        let todaySessions = state.sessions.filter { FocusClock.localDateString($0.start) == todayKey }
        let todayDistractions = state.distractions.filter { FocusClock.localDateString($0.at) == todayKey }
        let focused = todaySessions.reduce(0) { $0 + FocusTimer.focusedSeconds($1) }
        if todaySessions.isEmpty && todayDistractions.isEmpty {
            return "Today: no completed sessions yet"
        }
        return "Today: \(FocusFormat.duration(focused)) \u{00B7} \(FocusFormat.plural(todaySessions.count, "session")) \u{00B7} \(FocusFormat.plural(todayDistractions.count, "distraction"))"
    }

    static func formatTodayReport(_ state: TrackerState, now: Date) -> String {
        let todayKey = FocusClock.isoDate(now)
        let todaySessions = state.sessions
            .filter { FocusClock.localDateString($0.start) == todayKey }
            .sorted { $0.start < $1.start }
        let todayDistractions = state.distractions
            .filter { FocusClock.localDateString($0.at) == todayKey }
            .sorted { $0.at < $1.at }

        var lines: [String] = []
        lines.append("Today - \(FocusClock.formatDay(now))")
        lines.append("")

        if let active = state.active {
            let mode = FocusTimer.isPaused(active) ? "Paused" : "Focusing"
            lines.append("In progress: \(mode) on \(FocusFormat.label(active)) (session #\(active.id))")
            lines.append("  Started \(FocusClock.localTimeHM(active.start)), focused \(FocusFormat.duration(FocusTimer.focusedSeconds(active, now: now)))")
            let activeNotes = FocusTimer.distractionsFor(state, sessionId: active.id)
            lines.append("  \(FocusFormat.plural(activeNotes.count, "distraction")) logged")
            lines.append("")
        }

        if todaySessions.isEmpty {
            lines.append("No completed sessions recorded today.")
        } else {
            let totalFocus = todaySessions.reduce(0) { $0 + FocusTimer.focusedSeconds($1) }
            lines.append("Completed: \(FocusFormat.duration(totalFocus)) across \(FocusFormat.plural(todaySessions.count, "session"))")
            lines.append("")
            for session in todaySessions {
                let startHM = FocusClock.localTimeHM(session.start)
                let dur = FocusFormat.duration(FocusTimer.focusedSeconds(session))
                let count = FocusTimer.distractionsFor(state, sessionId: session.id).count
                lines.append("  #\(session.id)  \(startHM)  \(FocusFormat.label(session))  (\(dur), \(FocusFormat.plural(count, "distraction")))")
            }
        }

        if !todayDistractions.isEmpty {
            lines.append("")
            lines.append("Distractions today (\(todayDistractions.count))")
            for entry in todayDistractions {
                lines.append("  \(FocusClock.localTimeHM(entry.at))  \(entry.note)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func weekMonday(for day: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let startOfDay = calendar.startOfDay(for: day)
        let weekday = calendar.component(.weekday, from: startOfDay) // 1 = Sun, 2 = Mon, ...
        let daysFromMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: startOfDay) ?? startOfDay
    }

    static func formatWeeklyReview(_ state: TrackerState, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let monday = weekMonday(for: now)
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday) ?? monday
        let mondayKey = FocusClock.isoDate(monday)
        let sundayKey = FocusClock.isoDate(sunday)

        let sessions = state.sessions.filter {
            let key = FocusClock.localDateString($0.start)
            return key >= mondayKey && key <= sundayKey
        }
        let distractions = state.distractions.filter {
            let key = FocusClock.localDateString($0.at)
            return key >= mondayKey && key <= sundayKey
        }

        let yearFormatter = DateFormatter()
        yearFormatter.dateFormat = "yyyy"
        yearFormatter.timeZone = .current
        let year = yearFormatter.string(from: sunday)

        var lines: [String] = [
            "Week of \(FocusClock.formatDay(monday)) - \(FocusClock.formatDay(sunday)) \(year)",
            "",
        ]

        let totalFocused = sessions.reduce(0) { $0 + FocusTimer.focusedSeconds($1) }
        if sessions.isEmpty {
            lines.append("No sessions recorded this week.")
        } else {
            let avg = totalFocused / sessions.count
            lines.append("Focused time    \(FocusFormat.duration(totalFocused)) across \(FocusFormat.plural(sessions.count, "session"))")
            lines.append("Average session \(FocusFormat.duration(avg))")
        }
        lines.append("Distractions    \(distractions.count)")

        var dayTotals: [(date: Date, focused: Int, sessions: Int, distractions: Int)] = []
        for offset in 0..<7 {
            let day = calendar.date(byAdding: .day, value: offset, to: monday) ?? monday
            let key = FocusClock.isoDate(day)
            let daySessions = sessions.filter { FocusClock.localDateString($0.start) == key }
            let dayFocus = daySessions.reduce(0) { $0 + FocusTimer.focusedSeconds($1) }
            let dayDist = distractions.filter { FocusClock.localDateString($0.at) == key }.count
            dayTotals.append((day, dayFocus, daySessions.count, dayDist))
        }

        if !sessions.isEmpty {
            lines.append("")
            lines.append("By day")
            for item in dayTotals {
                let dayLabel = padRight(FocusClock.formatDay(item.date), 10)
                if item.sessions == 0 && item.distractions == 0 {
                    lines.append("  \(dayLabel)  \(padLeft("-", 7))")
                } else {
                    let focusStr = item.sessions > 0 ? FocusFormat.duration(item.focused) : "-"
                    let sessStr = padRight(FocusFormat.plural(item.sessions, "session"), 11)
                    let distStr = FocusFormat.plural(item.distractions, "distraction")
                    lines.append("  \(dayLabel)  \(padLeft(focusStr, 7))  \(sessStr)  \(distStr)")
                }
            }
        }

        if !distractions.isEmpty {
            var counts: [String: Int] = [:]
            for entry in distractions {
                let normalized = entry.note
                    .lowercased()
                    .split(whereSeparator: { $0.isWhitespace })
                    .joined(separator: " ")
                counts[normalized, default: 0] += 1
            }
            let topCommon = counts.sorted {
                if $0.value != $1.value { return $0.value > $1.value }
                return $0.key < $1.key
            }.prefix(5)
            lines.append("")
            lines.append("Most common distractions")
            for (note, count) in topCommon {
                lines.append("  \(padLeft(String(count), 3))  \(note)")
            }
        }

        struct BlockStats {
            let name: String
            let hours: String
            let focused: Int
            let sessions: Int
            let average: Int
            let perHour: Double?
        }

        var blocks: [BlockStats] = []
        for spec in timeBlocks {
            let blockSessions = sessions.filter { blockName(forHour: FocusClock.localHour($0.start)) == spec.name }
            if blockSessions.isEmpty { continue }
            let focus = blockSessions.reduce(0) { $0 + FocusTimer.focusedSeconds($1) }
            let count = blockSessions.reduce(0) { $0 + FocusTimer.distractionsFor(state, sessionId: $1.id).count }
            let rate: Double? = focus > 0 ? (Double(count) * 3600.0 / Double(focus)) : nil
            let hours = String(format: "%02d-%02d", spec.first, spec.end)
            blocks.append(BlockStats(
                name: spec.name,
                hours: hours,
                focused: focus,
                sessions: blockSessions.count,
                average: focus / blockSessions.count,
                perHour: rate
            ))
        }

        if !blocks.isEmpty {
            lines.append("")
            lines.append("Time of day (by session start)")
            for block in blocks {
                let rate = block.perHour.map { String(format: "%.1f", $0) } ?? "-"
                lines.append(
                    "  \(padRight(block.name, 9)) \(block.hours)  \(padLeft(FocusFormat.duration(block.focused), 7))  " +
                    "\(padRight(FocusFormat.plural(block.sessions, "session"), 11))  avg \(padLeft(FocusFormat.duration(block.average), 7))  " +
                    "\(rate) distractions/hr"
                )
            }
            let positive = blocks.filter { $0.focused > 0 }
            if !positive.isEmpty {
                lines.append("")
                lines.append("Patterns")
                if let most = positive.max(by: { $0.focused < $1.focused }) {
                    lines.append("  Most focused time this week was in the \(most.name.lowercased()).")
                }
                if positive.count > 1 {
                    if let longest = positive.max(by: { $0.average < $1.average }) {
                        lines.append("  Longest sessions on average: \(longest.name.lowercased()) (\(FocusFormat.duration(longest.average))).")
                    }
                    if let calmest = positive.min(by: { a, b in
                        let ra = a.perHour ?? Double.infinity
                        let rb = b.perHour ?? Double.infinity
                        if ra != rb { return ra < rb }
                        return a.focused > b.focused
                    }) {
                        lines.append("  Fewest distractions per focused hour: \(calmest.name.lowercased()).")
                    }
                }
                if let busiest = dayTotals.max(by: { $0.focused < $1.focused }) {
                    lines.append("  Most focused day: \(FocusClock.formatDay(busiest.date)) (\(FocusFormat.duration(busiest.focused))).")
                }
            }
        }

        if let active = state.active {
            lines.append("")
            lines.append("Session #\(active.id) is in progress and not included yet.")
        }

        return lines.joined(separator: "\n")
    }

    private static func padRight(_ text: String, _ width: Int) -> String {
        if text.count >= width { return text }
        return text + String(repeating: " ", count: width - text.count)
    }

    private static func padLeft(_ text: String, _ width: Int) -> String {
        if text.count >= width { return text }
        return String(repeating: " ", count: width - text.count) + text
    }
}

// MARK: - Calm Monospace Review Window

@MainActor
final class CalmTextWindowController: NSWindowController {
    private let textView: NSTextView
    private let refreshProvider: () -> String

    init(title: String, provider: @escaping () -> String) {
        self.refreshProvider = provider
        let rect = NSRect(x: 0, y: 0, width: 640, height: 460)
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.center()
        window.isReleasedWhenClosed = false

        let container = NSView(frame: rect)
        container.autoresizingMask = [.width, .height]

        let scrollView = NSScrollView(frame: NSRect(x: 16, y: 48, width: rect.width - 32, height: rect.height - 64))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .bezelBorder
        scrollView.autoresizingMask = [.width, .height]

        let tv = NSTextView(frame: scrollView.bounds)
        tv.isEditable = false
        tv.isSelectable = true
        tv.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.textContainerInset = NSSize(width: 12, height: 12)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        scrollView.documentView = tv
        self.textView = tv

        let refreshButton = NSButton(frame: NSRect(x: rect.width - 104, y: 12, width: 88, height: 28))
        refreshButton.title = "Refresh"
        refreshButton.bezelStyle = .rounded
        refreshButton.autoresizingMask = [.minXMargin, .maxYMargin]

        container.addSubview(scrollView)
        container.addSubview(refreshButton)
        window.contentView = container

        super.init(window: window)

        refreshButton.target = self
        refreshButton.action = #selector(refreshContent)
        refreshContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc func refreshContent() {
        textView.string = refreshProvider()
    }

    func present() {
        refreshContent()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Menu Bar Controller

@MainActor
final class FocusMenuBarApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store: FocusStore
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var timer: Timer?
    private var todayWindow: CalmTextWindowController?
    private var weekWindow: CalmTextWindowController?

    init(store: FocusStore) {
        self.store = store
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        updateTitle()
        rebuildMenu()

        // Calm 15-second refresh so the bar never ticks nervously every second
        // while staying synced with external CLI or editor updates.
        timer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateTitle()
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateTitle()
        rebuildMenu()
    }

    private func loadStateQuietly() -> TrackerState? {
        do {
            return try store.load()
        } catch {
            return nil
        }
    }

    private func updateTitle() {
        guard let button = statusItem.button else { return }
        let now = Date()
        let title: String
        if let state = loadStateQuietly() {
            title = FocusFormat.statusBarTitle(session: state.active, now: now)
        } else {
            title = "Focus"
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
        button.toolTip = "Focus Session Tracker (local-only)"
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let now = Date()

        let state: TrackerState
        do {
            state = try store.load()
        } catch {
            let errItem = NSMenuItem(title: "Data file could not be read", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
            menu.addItem(.separator())
            menu.addItem(makeItem("Quit", action: #selector(quitApp), key: "q"))
            return
        }

        if let active = state.active {
            let mode = FocusTimer.isPaused(active) ? "Paused" : "Focusing"
            let header = NSMenuItem(
                title: "\(mode): \(FocusFormat.label(active))",
                action: nil,
                keyEquivalent: ""
            )
            header.isEnabled = false
            menu.addItem(header)

            let focused = FocusFormat.duration(FocusTimer.focusedSeconds(active, now: now))
            let distCount = FocusTimer.distractionsFor(state, sessionId: active.id).count
            let detail = NSMenuItem(
                title: "Started \(FocusClock.localTimeHM(active.start)) \u{00B7} \(focused) \u{00B7} \(FocusFormat.plural(distCount, "distraction"))",
                action: nil,
                keyEquivalent: ""
            )
            detail.isEnabled = false
            menu.addItem(detail)
        } else {
            let idle = NSMenuItem(title: "No active session", action: nil, keyEquivalent: "")
            idle.isEnabled = false
            menu.addItem(idle)
        }

        menu.addItem(.separator())

        if let active = state.active {
            let pauseTitle = FocusTimer.isPaused(active) ? "Resume Session" : "Pause Session"
            menu.addItem(makeItem(pauseTitle, action: #selector(togglePauseResume), key: "p"))
            menu.addItem(makeItem("Log Distraction...", action: #selector(promptDistraction), key: "d"))
            menu.addItem(makeItem("Stop Session", action: #selector(stopSession), key: "s"))
        } else {
            menu.addItem(makeItem("Start Session...", action: #selector(promptStartSession), key: "s"))
            menu.addItem(makeItem("Log Distraction...", action: #selector(promptDistraction), key: "d"))
        }

        menu.addItem(.separator())

        let todayLine = NSMenuItem(title: FocusReports.todaySummaryLine(state, now: now), action: nil, keyEquivalent: "")
        todayLine.isEnabled = false
        menu.addItem(todayLine)
        menu.addItem(makeItem("Today's Summary", action: #selector(openTodaySummary), key: "t"))
        menu.addItem(makeItem("Open Weekly Review", action: #selector(openWeeklyReview), key: "w"))

        menu.addItem(.separator())
        menu.addItem(makeItem("Quit", action: #selector(quitApp), key: "q"))
    }

    private func makeItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Focus Session Tracker"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func promptStartSession() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Start Focus Session"
        alert.informativeText = "Optional task label (leave blank for an untitled session)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = "e.g. Write project report"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            var state = try store.load()
            try FocusTimer.startSession(&state, now: Date(), task: input.stringValue)
            try store.save(state)
            updateTitle()
            rebuildMenu()
        } catch {
            showError(error)
        }
    }

    @objc private func togglePauseResume() {
        do {
            var state = try store.load()
            guard let active = state.active else { return }
            if FocusTimer.isPaused(active) {
                try FocusTimer.resumeSession(&state, now: Date())
            } else {
                try FocusTimer.pauseSession(&state, now: Date())
            }
            try store.save(state)
            updateTitle()
            rebuildMenu()
        } catch {
            showError(error)
        }
    }

    @objc private func promptDistraction() {
        let now = Date()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Log Distraction"
        alert.informativeText = "Time: \(FocusClock.formatTimeHM(now)). Note what pulled your attention away."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Log")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = "e.g. email notification, phone"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let note = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        do {
            var state = try store.load()
            try FocusTimer.logDistraction(&state, now: now, note: note)
            try store.save(state)
            updateTitle()
            rebuildMenu()
        } catch {
            showError(error)
        }
    }

    @objc private func stopSession() {
        do {
            var state = try store.load()
            try FocusTimer.stopSession(&state, now: Date())
            try store.save(state)
            updateTitle()
            rebuildMenu()
            todayWindow?.refreshContent()
            weekWindow?.refreshContent()
        } catch {
            showError(error)
        }
    }

    @objc private func openTodaySummary() {
        if todayWindow == nil {
            todayWindow = CalmTextWindowController(title: "Today's Summary") { [store] in
                do {
                    let state = try store.load()
                    return FocusReports.formatTodayReport(state, now: Date())
                } catch {
                    return error.localizedDescription
                }
            }
        }
        todayWindow?.present()
    }

    @objc private func openWeeklyReview() {
        if weekWindow == nil {
            weekWindow = CalmTextWindowController(title: "Weekly Review") { [store] in
                do {
                    let state = try store.load()
                    return FocusReports.formatWeeklyReview(state, now: Date())
                } catch {
                    return error.localizedDescription
                }
            }
        }
        weekWindow?.present()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - Headless CLI Verification Mode & Entrypoint

struct HeadlessStatusPayload: Codable {
    let state: String
    let bar: String
    let focusedSeconds: Int
    let pausedSeconds: Int
    let distractions: Int
    let sessionId: Int?
    let task: String?
    let todayLine: String

    enum CodingKeys: String, CodingKey {
        case state
        case bar
        case focusedSeconds = "focused_seconds"
        case pausedSeconds = "paused_seconds"
        case distractions
        case sessionId = "session_id"
        case task
        case todayLine = "today_line"
    }
}

func runHeadless(action: String, args: [String], store: FocusStore, now: Date) -> Int32 {
    do {
        switch action {
        case "bar":
            let state = try store.load()
            print(FocusFormat.statusBarTitle(session: state.active, now: now))
        case "status-json":
            let state = try store.load()
            let active = state.active
            let mode: String
            let focused: Int
            let paused: Int
            let distCount: Int
            if let active = active {
                mode = FocusTimer.isPaused(active) ? "paused" : "focusing"
                focused = FocusTimer.focusedSeconds(active, now: now)
                paused = FocusTimer.pausedSeconds(active, now: now)
                distCount = FocusTimer.distractionsFor(state, sessionId: active.id).count
            } else {
                mode = "idle"
                focused = 0
                paused = 0
                distCount = 0
            }
            let payload = HeadlessStatusPayload(
                state: mode,
                bar: FocusFormat.statusBarTitle(session: active, now: now),
                focusedSeconds: focused,
                pausedSeconds: paused,
                distractions: distCount,
                sessionId: active?.id,
                task: active?.task,
                todayLine: FocusReports.todaySummaryLine(state, now: now)
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(payload)
            if let jsonText = String(data: data, encoding: .utf8) {
                print(jsonText)
            }
        case "start":
            var state = try store.load()
            let task = args.isEmpty ? nil : args.joined(separator: " ")
            let session = try FocusTimer.startSession(&state, now: now, task: task)
            try store.save(state)
            print("Started session #\(session.id): \(FocusFormat.label(session))")
        case "pause":
            var state = try store.load()
            let session = try FocusTimer.pauseSession(&state, now: now)
            try store.save(state)
            print("Paused session #\(session.id)")
        case "resume":
            var state = try store.load()
            let session = try FocusTimer.resumeSession(&state, now: now)
            try store.save(state)
            print("Resumed session #\(session.id)")
        case "stop":
            var state = try store.load()
            let session = try FocusTimer.stopSession(&state, now: now)
            try store.save(state)
            print("Stopped session #\(session.id)")
        case "distract":
            var state = try store.load()
            let note = args.joined(separator: " ")
            let entry = try FocusTimer.logDistraction(&state, now: now, note: note)
            try store.save(state)
            print("Logged distraction: \(entry.note)")
        case "today":
            let state = try store.load()
            print(FocusReports.formatTodayReport(state, now: now))
        case "week":
            let state = try store.load()
            print(FocusReports.formatWeeklyReview(state, now: now))
        default:
            fputs("Unknown headless action: \(action)\n", stderr)
            return 2
        }
        return 0
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        return 1
    }
}

func parseArguments(_ rawArgs: [String]) -> (dataPath: String?, nowOverride: Date?, headlessAction: String?, positional: [String]) {
    var dataPath: String?
    var nowOverride: Date?
    var headlessAction: String?
    var positional: [String] = []

    var i = 0
    while i < rawArgs.count {
        let arg = rawArgs[i]
        if arg == "--data", i + 1 < rawArgs.count {
            dataPath = rawArgs[i + 1]
            i += 2
        } else if arg == "--now", i + 1 < rawArgs.count {
            nowOverride = FocusClock.fromISO(rawArgs[i + 1])
            i += 2
        } else if arg == "--headless", i + 1 < rawArgs.count {
            headlessAction = rawArgs[i + 1]
            i += 2
        } else {
            positional.append(arg)
            i += 1
        }
    }
    return (dataPath, nowOverride, headlessAction, positional)
}

let parsed = parseArguments(Array(CommandLine.arguments.dropFirst()))
let focusStore = FocusStore(url: FocusStore.resolveURL(explicitPath: parsed.dataPath))

if let action = parsed.headlessAction {
    let code = runHeadless(action: action, args: parsed.positional, store: focusStore, now: parsed.nowOverride ?? Date())
    exit(code)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = FocusMenuBarApp(store: focusStore)
    app.delegate = delegate
    app.run()
}
