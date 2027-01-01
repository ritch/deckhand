import Foundation
import SQLite3

public struct StoreError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

public struct Project: Identifiable, Hashable {
    public let id: Int64
    public var name: String
    public init(id: Int64, name: String) { self.id = id; self.name = name }
}

/// What one session spent on one model.
public struct ModelCost: Hashable {
    public var model: String
    public var total = 0.0, today = 0.0, last7Days = 0.0, month = 0.0
}

public struct Session: Identifiable, Hashable {
    public let id: String
    public var title: String, cwd: String?, branch: String?, path: String?
    public var lastActivity: Date
    public var mainCost: Double, subagentCost: Double
    public var projectID: Int64?, note: String
    /// Most expensive first.
    public var models: [ModelCost] = []
    public var cost: Double { mainCost + subagentCost }
}

public struct Snapshot {
    public var sessions: [Session] = [], projects: [Project] = []
    public var today = 0.0, last7Days = 0.0, month = 0.0
    public var unpricedModels: [String] = []
    /// The last 7 days, today last.
    public var activity: [DayActivity] = []
    public init() {}
}

/// SQLite storage. Costs stay here after Claude Code deletes old transcripts.
public final class Store: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var cache: [String: OpaquePointer] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(db, 5000)
        try exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS response(
          key TEXT PRIMARY KEY, session_id TEXT NOT NULL, ts REAL NOT NULL, model TEXT NOT NULL,
          input INT, output INT, cache_read INT, write_5m INT, write_1h INT, searches INT, fast INT, us INT,
          cost REAL, is_sub INT NOT NULL) WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS response_session ON response(session_id, is_sub, ts, cost);
        CREATE INDEX IF NOT EXISTS response_model ON response(session_id, model, ts, cost);
        CREATE INDEX IF NOT EXISTS response_ts ON response(ts, cost);
        CREATE TABLE IF NOT EXISTS session(
          id TEXT PRIMARY KEY, custom_title TEXT, desktop_title TEXT, ai_title TEXT, first_prompt TEXT,
          cwd TEXT, branch TEXT, path TEXT, mtime REAL);
        CREATE TABLE IF NOT EXISTS file(path TEXT PRIMARY KEY, size INT, mtime REAL, offset INT);
        CREATE TABLE IF NOT EXISTS project(id INTEGER PRIMARY KEY, name TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS session_meta(session_id TEXT PRIMARY KEY, project_id INT, note TEXT NOT NULL DEFAULT '');
        CREATE TABLE IF NOT EXISTS work(start_ms INT, end_ms INT, PRIMARY KEY(start_ms, end_ms)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS human(ms INTEGER PRIMARY KEY);
        """)
        var version = 0
        try run("PRAGMA user_version") { version = Int(sqlite3_column_int64($0, 0)) }
        if version < 1 {
            // Files read before agent hours existed are read once more from the start. Costs don't change.
            try transaction {
                try exec("""
                ALTER TABLE file ADD COLUMN last_ms INT NOT NULL DEFAULT 0;
                ALTER TABLE file ADD COLUMN waiting TEXT NOT NULL DEFAULT '';
                UPDATE file SET size=-1, offset=0;
                PRAGMA user_version=1;
                """)
            }
        }
    }

    deinit {
        cache.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(db)
    }

    private func failure() -> StoreError { StoreError(message: "Database: " + String(cString: sqlite3_errmsg(db))) }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    @discardableResult
    private func run(_ sql: String, _ args: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        var st = cache[sql]
        if st == nil {
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw failure() }
            cache[sql] = st
        }
        guard let st else { throw failure() }
        defer { sqlite3_reset(st); sqlite3_clear_bindings(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(st, n, v, -1, Self.transient)
            case let v as Bool: sqlite3_bind_int64(st, n, v ? 1 : 0)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            case let v as Int64: sqlite3_bind_int64(st, n, v)
            case let v as Double: sqlite3_bind_double(st, n, v)
            default: sqlite3_bind_null(st, n)
            }
        }
        while true {
            switch sqlite3_step(st) {
            case SQLITE_ROW: row?(st)
            case SQLITE_DONE: return Int(sqlite3_changes(db))
            default: throw failure()
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }

    // MARK: Scanning

    struct FileState { var size: Int64, mtime: Double, offset: Int64, resume: Resume }

    func fileStates() throws -> [String: FileState] {
        var out: [String: FileState] = [:]
        try run("SELECT path,size,mtime,offset,last_ms,waiting FROM file") {
            out[text($0, 0) ?? ""] = FileState(size: sqlite3_column_int64($0, 1), mtime: sqlite3_column_double($0, 2),
                                               offset: sqlite3_column_int64($0, 3),
                                               resume: Resume(lastMs: sqlite3_column_int64($0, 4),
                                                              waiting: Set((text($0, 5) ?? "").split(separator: ",").map(String.init))))
        }
        return out
    }

    func save(_ f: ParsedFile, size: Int64, mtime: Double) throws {
        try transaction {
            for r in f.rows {
                // A response is logged several times as it streams, and again in forks. Keep its
                // largest version once, under the session that was read first.
                try run("""
                INSERT INTO response VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(key) DO UPDATE SET input=excluded.input, output=excluded.output,
                  cache_read=excluded.cache_read, write_5m=excluded.write_5m, write_1h=excluded.write_1h,
                  searches=excluded.searches, fast=excluded.fast, us=excluded.us, cost=excluded.cost
                WHERE excluded.cost > ifnull(cost,-1)
                """, [r.key, r.sessionID, r.timestamp, r.model, r.usage.input, r.usage.output, r.usage.cacheRead,
                      r.usage.cacheWrite5m, r.usage.cacheWrite1h, r.usage.webSearches, r.usage.fast,
                      r.usage.usRegion, r.cost, r.isSubagent])
            }
            // A fork repeats its parent's steps with the same times, so the times are the key.
            for w in f.work { try run("INSERT OR IGNORE INTO work VALUES(?,?)", [w.start, w.end]) }
            for ms in f.humanMs { try run("INSERT OR IGNORE INTO human VALUES(?)", [ms]) }
            if f.isSubagent {
                try run("INSERT OR IGNORE INTO session(id,cwd,branch,mtime) VALUES(?,?,?,?)", [f.sessionID, f.cwd, f.branch, mtime])
            } else {
                try run("""
                INSERT INTO session(id,custom_title,ai_title,first_prompt,cwd,branch,path,mtime) VALUES(?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET custom_title=ifnull(excluded.custom_title,custom_title),
                  ai_title=ifnull(excluded.ai_title,ai_title), first_prompt=ifnull(first_prompt,excluded.first_prompt),
                  cwd=CASE WHEN path IS NULL THEN ifnull(excluded.cwd,cwd) ELSE ifnull(cwd,excluded.cwd) END,
                  branch=ifnull(excluded.branch,branch), path=excluded.path, mtime=excluded.mtime
                """, [f.sessionID, f.customTitle, f.aiTitle, f.firstPrompt, f.cwd, f.branch, f.path, mtime])
            }
            try run("INSERT OR REPLACE INTO file VALUES(?,?,?,?,?,?)", [f.path, size, mtime, Int64(f.endOffset),
                                                                            f.resume.lastMs, f.resume.waiting.sorted().joined(separator: ",")])
        }
    }

    func forget(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try transaction {
            for p in paths {
                try run("DELETE FROM file WHERE path=?", [p])
                try run("UPDATE session SET path=NULL WHERE path=?", [p])
            }
        }
    }

    func saveDesktopTitles(_ titles: [String: String]) throws {
        try transaction {
            for (id, title) in titles {
                try run("UPDATE session SET desktop_title=? WHERE id=? AND desktop_title IS NOT ?", [title, id, title])
            }
        }
    }

    // MARK: Projects and notes

    @discardableResult
    public func addProject(_ name: String) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO project(name) VALUES(?)", [name])
        return sqlite3_last_insert_rowid(db)
    }

    public func renameProject(_ id: Int64, to name: String) throws {
        try run("UPDATE project SET name=? WHERE id=?", [name, id])
    }

    /// Sessions and their notes stay; they become unsorted.
    public func deleteProject(_ id: Int64) throws {
        try transaction {
            try run("UPDATE session_meta SET project_id=NULL WHERE project_id=?", [id])
            try run("DELETE FROM project WHERE id=?", [id])
        }
    }

    public func assign(_ sessions: [String], to project: Int64?) throws {
        try transaction {
            for s in sessions {
                try run("""
                INSERT INTO session_meta(session_id,project_id) VALUES(?,?)
                ON CONFLICT(session_id) DO UPDATE SET project_id=excluded.project_id
                """, [s, project])
            }
        }
    }

    public func setNote(_ note: String, for session: String) throws {
        try run("""
        INSERT INTO session_meta(session_id,note) VALUES(?,?)
        ON CONFLICT(session_id) DO UPDATE SET note=excluded.note
        """, [session, note])
    }

    // MARK: Reading

    public func snapshot(now: Date = Date(), calendar: Calendar = .current) throws -> Snapshot {
        var out = Snapshot()
        try run("SELECT id,name FROM project ORDER BY name COLLATE NOCASE") {
            out.projects.append(Project(id: sqlite3_column_int64($0, 0), name: text($0, 1) ?? ""))
        }
        try run("""
        SELECT s.id, s.custom_title, s.desktop_title, s.ai_title, s.first_prompt, s.cwd, s.branch, s.path,
               ifnull(r.last, s.mtime), ifnull(r.main,0), ifnull(r.sub,0), m.project_id, ifnull(m.note,'')
        FROM session s
        LEFT JOIN (SELECT session_id, max(ts) last, sum(CASE WHEN is_sub=0 THEN cost END) main,
                   sum(CASE WHEN is_sub=1 THEN cost END) sub FROM response GROUP BY session_id) r ON r.session_id=s.id
        LEFT JOIN session_meta m ON m.session_id=s.id
        WHERE r.session_id IS NOT NULL OR s.first_prompt IS NOT NULL
        """) { r in
            let title = (1...4).lazy.compactMap { text(r, Int32($0)) }.first { !$0.isEmpty } ?? "Untitled session"
            out.sessions.append(Session(
                id: text(r, 0) ?? "", title: title.components(separatedBy: .newlines)[0], cwd: text(r, 5),
                branch: text(r, 6), path: text(r, 7),
                lastActivity: Date(timeIntervalSince1970: sqlite3_column_double(r, 8)),
                mainCost: sqlite3_column_double(r, 9), subagentCost: sqlite3_column_double(r, 10),
                projectID: sqlite3_column_type(r, 11) == SQLITE_NULL ? nil : sqlite3_column_int64(r, 11),
                note: text(r, 12) ?? ""))
        }
        let day = calendar.startOfDay(for: now)
        let week = calendar.date(byAdding: .day, value: -6, to: day) ?? day
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? day
        out.today = try total(since: day)
        out.last7Days = try total(since: week)
        out.month = try total(since: month)
        let models = try modelCosts(day: day, week: week, month: month)
        for i in out.sessions.indices { out.sessions[i].models = models[out.sessions[i].id] ?? [] }
        try run("SELECT DISTINCT model FROM response WHERE cost IS NULL ORDER BY model") {
            out.unpricedModels.append(text($0, 0) ?? "")
        }
        out.activity = try activity(days: 7, now: now, calendar: calendar)
        return out
    }

    public func activity(days: Int, now: Date = Date(), calendar: Calendar = .current) throws -> [DayActivity] {
        let today = calendar.startOfDay(for: now)
        let starts = (0...days).compactMap { calendar.date(byAdding: .day, value: $0 - days + 1, to: today) }
        guard let first = starts.first else { return [] }
        let from = Int64(first.timeIntervalSince1970 * 1000)
        var work: [WorkSpan] = [], human: [Int64] = []
        try run("SELECT start_ms,end_ms FROM work WHERE start_ms>=?", [from - Activity.longestStepMs]) {
            work.append(WorkSpan(start: sqlite3_column_int64($0, 0), end: sqlite3_column_int64($0, 1)))
        }
        try run("SELECT ms FROM human WHERE ms>=? ORDER BY ms", [from - Activity.joinMs]) { human.append(sqlite3_column_int64($0, 0)) }
        return Activity.days(starts: starts, work: work, human: human)
    }

    private func modelCosts(day: Date, week: Date, month: Date) throws -> [String: [ModelCost]] {
        var out: [String: [ModelCost]] = [:]
        try run("""
        SELECT session_id, model, ifnull(sum(cost),0), ifnull(sum(CASE WHEN ts>=? THEN cost END),0),
               ifnull(sum(CASE WHEN ts>=? THEN cost END),0), ifnull(sum(CASE WHEN ts>=? THEN cost END),0)
        FROM response GROUP BY session_id, model
        """, [day.timeIntervalSince1970, week.timeIntervalSince1970, month.timeIntervalSince1970]) { r in
            let id = text(r, 0) ?? "", name = Pricing.family(text(r, 1) ?? "")
            var list = out[id] ?? []
            // Two IDs can name one model, such as with and without a date.
            let i = list.firstIndex { $0.model == name } ?? list.count
            if i == list.count { list.append(ModelCost(model: name)) }
            list[i].total += sqlite3_column_double(r, 2)
            list[i].today += sqlite3_column_double(r, 3)
            list[i].last7Days += sqlite3_column_double(r, 4)
            list[i].month += sqlite3_column_double(r, 5)
            out[id] = list
        }
        return out.mapValues { $0.sorted { ($1.total, $0.model) < ($0.total, $1.model) } }
    }

    public func total(since: Date? = nil) throws -> Double {
        var v = 0.0
        try run("SELECT ifnull(sum(cost),0) FROM response WHERE ts>=?", [since?.timeIntervalSince1970 ?? 0]) {
            v = sqlite3_column_double($0, 0)
        }
        return v
    }

    public func responseCount() throws -> Int {
        var v = 0
        try run("SELECT count(*) FROM response") { v = Int(sqlite3_column_int64($0, 0)) }
        return v
    }
}

private func text(_ st: OpaquePointer, _ i: Int32) -> String? {
    sqlite3_column_text(st, i).map { String(cString: $0) }
}
