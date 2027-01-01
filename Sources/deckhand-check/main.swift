import DeckhandCore
import Foundation

// Runs the core checks without Xcode. With a folder argument, prints totals for real transcripts instead.
var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok    \(name)" : "FAIL  \(name)"); if !ok { failures += 1 } }
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

let fm = FileManager.default
let temp = fm.temporaryDirectory.appendingPathComponent("deckhand-check-\(UUID().uuidString)")
try fm.createDirectory(at: temp, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: temp) }

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--link" {
    print(try DesktopApp.link(for: CommandLine.arguments[2], support: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Claude")))
} else if CommandLine.arguments.count > 1 {
    let store = try Store(path: temp.appendingPathComponent("db").path)
    let scanner = SessionScanner(store: store, projects: URL(fileURLWithPath: CommandLine.arguments[1]), desktopSessions: nil)
    var t = Date()
    let failed = try scanner.scan()
    print("first scan %.1fs, unreadable files %d".replacingOccurrences(of: "%.1f", with: String(format: "%.1f", -t.timeIntervalSinceNow)).replacingOccurrences(of: "%d", with: "\(failed.count)"))
    t = Date(); try scanner.scan()
    print("second scan", String(format: "%.2fs", -t.timeIntervalSinceNow))
    t = Date(); let s = try store.snapshot()
    print("snapshot", String(format: "%.2fs", -t.timeIntervalSinceNow), "sessions", s.sessions.count, "unpriced", s.unpricedModels)
    t = Date(); let days = try store.activity(days: 14)
    print("activity", String(format: "%.2fs", -t.timeIntervalSinceNow))
    for d in days { print(d.start.formatted(.iso8601.year().month().day().dateSeparator(.dash)), String(format: "%.2f %.2f", d.agentHours, d.humanHours), times(d.ratio)) }
    func times(_ r: Double?) -> String { r.map { String(format: "%.1fx", $0) } ?? "-" }
    for (name, all, given) in [("today", s.today, \ModelCost.today), ("week", s.last7Days, \.last7Days), ("month", s.month, \.month), ("all", try store.total(), \.total)] {
        print("models", name, String(format: "%.2f %.2f", all, s.sessions.flatMap(\.models).reduce(0) { $0 + $1[keyPath: given] }))
    }
    var byModel: [String: Double] = [:]; for m in s.sessions.flatMap(\.models) { byModel[m.model, default: 0] += m.month }
    print(byModel.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.2f", $0.value))" }.joined(separator: ", "))
    print("unique", try store.responseCount(), "total", String(format: "%.2f", try store.total()),
          "subagents", String(format: "%.2f", s.sessions.reduce(0) { $0 + $1.subagentCost }),
          "listed", String(format: "%.2f", s.sessions.reduce(0) { $0 + $1.cost }))
} else {
    var u = Usage(); u.input = 1_000_000; u.output = 1_000_000; u.cacheRead = 1_000_000; u.cacheWrite5m = 1_000_000; u.cacheWrite1h = 1_000_000
    check(near(Pricing.cost(model: "claude-opus-5-6", usage: u)!, 4 + 20 + 0.2 + 5 + 8), "Opus 5.6 prices")
    var h = Usage(); h.input = 100_000
    check(near(Pricing.cost(model: "claude-haiku-5-5", usage: h)!, 0.01), "Haiku 5.5 short prompt")
    h.input = 200_000
    check(near(Pricing.cost(model: "claude-haiku-5-5", usage: h)!, 0.1), "Haiku 5.5 long prompt")
    check(Pricing.cost(model: "claude-haiku-4-5-20251001", usage: h) != nil, "dated model ID is priced")
    check(Pricing.cost(model: "claude-opus-5-9", usage: h) == nil, "unknown model is not guessed")

    let a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222"
    let root = temp.appendingPathComponent("projects"), proj = root.appendingPathComponent("-tmp-app")
    try fm.createDirectory(at: proj.appendingPathComponent("\(a)/subagents"), withIntermediateDirectories: true)
    func row(_ id: String, _ session: String, out: Int, model: String = "claude-opus-5-6") -> String {
        #"{"type":"assistant","sessionId":"\#(session)","requestId":"r","cwd":"/tmp/app","gitBranch":"main","timestamp":"2026-12-30T12:00:00.000Z","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":0,"output_tokens":\#(out)}}}"# + "\n"
    }
    let fileA = proj.appendingPathComponent("\(a).jsonl")
    let user = #"{"type":"user","sessionId":"\#(a)","cwd":"/tmp/app","message":{"role":"user","content":"Fix the export bug"}}"# + "\n"
    try (user + row("m1", a, out: 10_000) + row("m1", a, out: 50_000)).write(to: fileA, atomically: true, encoding: .utf8)
    try row("s1", a, out: 100_000).write(to: proj.appendingPathComponent("\(a)/subagents/agent-1.jsonl"), atomically: true, encoding: .utf8)
    Thread.sleep(forTimeInterval: 0.05)
    try (row("m1", b, out: 50_000) + row("m2", b, out: 50_000)).write(to: proj.appendingPathComponent("\(b).jsonl"), atomically: true, encoding: .utf8)

    let dbPath = temp.appendingPathComponent("db").path
    var store = try Store(path: dbPath)
    var scanner = SessionScanner(store: store, projects: root, desktopSessions: nil)
    try scanner.scan()
    func session(_ id: String) throws -> Session? { try store.snapshot().sessions.first { $0.id == id } }
    check(try session(a)?.title == "Fix the export bug", "title falls back to first prompt")
    check(near(try session(a)!.mainCost, 1), "streamed duplicates count once, at the final size")
    check(near(try session(a)!.subagentCost, 2), "subagent cost is separate, under its parent")
    check(near(try session(b)!.cost, 1), "a fork does not count copied responses again")

    let mixed = "66666666-6666-4666-8666-666666666666", mixedFile = proj.appendingPathComponent("\(mixed).jsonl")
    try (row("x1", mixed, out: 50_000) + row("x2", mixed, out: 10_000, model: "claude-haiku-4-5-20251001") + row("x3", mixed, out: 10_000, model: "claude-haiku-4-5")
        + row("x4", mixed, out: 50_000).replacingOccurrences(of: "2026-12-30T", with: "2026-12-01T")).write(to: mixedFile, atomically: true, encoding: .utf8)
    try scanner.scan()
    let m = try store.snapshot(now: Date(timeIntervalSince1970: 1_798_632_000)).sessions.first { $0.id == mixed }!.models
    check(m.map(\.model) == ["opus-5-6", "haiku-4-5"] && near(m[0].total, 2) && near(m[1].total, 0.1), "cost is split by model, dated IDs together")
    check(near(m[0].today, 1) && near(m[0].last7Days, 1) && near(m[0].month, 2), "model costs by day, week and month")
    // Leave the totals below as they were.
    try fm.removeItem(at: mixedFile); store = try Store(path: temp.appendingPathComponent("db2").path)
    scanner = SessionScanner(store: store, projects: root, desktopSessions: nil); try scanner.scan()

    let line = row("m3", a, out: 50_000), half = line.index(line.startIndex, offsetBy: 80)
    func append(_ s: Substring) throws { let f = try FileHandle(forWritingTo: fileA); try f.seekToEnd(); try f.write(contentsOf: Data(s.utf8)); try f.close() }
    try append(line[..<half]); try scanner.scan()
    check(near(try session(a)!.mainCost, 1), "half-written line is ignored")
    try append(line[half...]); try scanner.scan()
    check(near(try session(a)!.mainCost, 2), "line is counted once it is complete")
    try scanner.scan()
    check(near(try store.total(), 5), "rescanning changes nothing")

    let p = try store.addProject("Web app")
    try store.assign([a], to: p); try store.setNote("it's half done", for: a)
    try fm.removeItem(at: fileA)
    store = try Store(path: temp.appendingPathComponent("db2").path)
    scanner = SessionScanner(store: store, projects: root, desktopSessions: nil)
    try scanner.scan()
    check(try near(session(a)!.cost, 4) && session(a)!.path == nil, "cost survives transcript deletion")
    check(try session(a)!.note == "it's half done" && session(a)!.projectID == p, "note and project survive a restart")
    try store.deleteProject(p)
    check(try session(a)!.projectID == nil && session(a)!.note == "it's half done", "deleting a project keeps sessions and notes")
    let s = try store.snapshot(now: Date(timeIntervalSince1970: 1_798_632_000 + 86_400 * 2))
    check(near(s.today, 0) && near(s.last7Days, 5), "day and week totals")

    // Agent hours. Times are minutes after noon UTC on 2026-12-29.
    let c = "33333333-3333-4333-8333-333333333333", noon = 1_798_545_600.0
    func at(_ m: Double) -> String { ISO8601DateFormatter.string(from: Date(timeIntervalSince1970: noon + m * 60), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds]) }
    func says(_ m: Double, _ id: String = c) -> String { #"{"type":"user","origin":{"kind":"human"},"sessionId":"\#(id)","timestamp":"\#(at(m))","message":{"content":"go"}}"# + "\n" }
    func auto(_ m: Double) -> String { #"{"type":"user","origin":{"kind":"task-notification"},"sessionId":"\#(c)","timestamp":"\#(at(m))","message":{"content":"done"}}"# + "\n" }
    func calls(_ m: Double, _ tool: String, _ id: String) -> String { #"{"type":"assistant","sessionId":"\#(c)","timestamp":"\#(at(m))","message":{"usage":{},"content":[{"type":"tool_use","id":"\#(id)","name":"\#(tool)"}]}}"# + "\n" }
    func result(_ m: Double, _ id: String, _ extra: String = "") -> String { #"{"type":"user","sessionId":"\#(c)","timestamp":"\#(at(m))",\#(extra)"message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)"}]}}"# + "\n" }
    let workRoot = temp.appendingPathComponent("work"), workProj = workRoot.appendingPathComponent("-tmp-work")
    try fm.createDirectory(at: workProj.appendingPathComponent("\(c)/subagents"), withIntermediateDirectories: true)
    let fileC = workProj.appendingPathComponent("\(c).jsonl")
    let hoursStore = try Store(path: temp.appendingPathComponent("hours").path)
    let hoursScanner = SessionScanner(store: hoursStore, projects: workRoot, desktopSessions: nil)
    var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt
    func minutes(_ day: Double = 0) throws -> (agents: Double, you: Double) {
        let d = try hoursStore.activity(days: 1, now: Date(timeIntervalSince1970: noon + day * 86_400), calendar: utc)[0]
        return (d.agentHours * 60, d.humanHours * 60)
    }
    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
    // You ask at 0. Claude works 2 min, runs a 3 min command, then starts an agent it waits 9 min for.
    var log = says(0) + calls(2, "Bash", "t1") + result(5, "t1") + calls(6, "Agent", "t2")
    try log.write(to: fileC, atomically: true, encoding: .utf8)
    try (auto(6) + calls(10, "Bash", "s1") + result(14, "s1")).write(to: workProj.appendingPathComponent("\(c)/subagents/agent-1.jsonl"), atomically: true, encoding: .utf8)
    try hoursScanner.scan()
    log += result(15, "t2") + calls(16, "Bash", "t3")
    try log.write(to: fileC, atomically: true, encoding: .utf8); try hoursScanner.scan()
    check(try close(minutes().agents, 6 + 8 + 1), "subagents add up, waiting for them does not, across two scans")
    check(try close(minutes().you, 5), "one message counts as 5 minutes of you")
    // A 3 hour wait for a permission, an idle hour, an automatic message, then a question you answer.
    log += result(196, "t3") + auto(256) + calls(257, "AskUserQuestion", "t4") + result(290, "t4", #""toolUseResult":{"answers":{}},"#) + says(300)
    try log.write(to: fileC, atomically: true, encoding: .utf8); try hoursScanner.scan()
    check(try close(minutes().agents, 15 + 10 + 1), "long waits are capped and idle time is not work")
    check(try close(minutes().you, 5 + 5 + 10), "answers count as you, automatic messages do not")
    try log.replacingOccurrences(of: c, with: b).write(to: workProj.appendingPathComponent("\(b).jsonl"), atomically: true, encoding: .utf8)
    try hoursScanner.scan()
    check(try close(minutes().agents, 26) && close(minutes().you, 20), "a fork does not count copied work again")
    try (says(715, b) + calls(725, "Bash", "t9").replacingOccurrences(of: c, with: b)).write(to: workProj.appendingPathComponent("late.jsonl"), atomically: true, encoding: .utf8)
    try hoursScanner.scan()
    check(try close(minutes().agents, 31) && close(minutes(1).agents, 5), "work across midnight is split between the days")

    let app = temp.appendingPathComponent("Claude"), current = app.appendingPathComponent("claude-code-sessions/acc/org"), other = app.appendingPathComponent("claude-code-sessions/acc/old")
    for f in [current, other] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
    func put(_ s: String, _ url: URL) throws { try s.write(to: url, atomically: true, encoding: .utf8) }
    try put(#"{"lastKnownAccountUuid":"acc","lastActiveOrgUuid":"org"}"#, app.appendingPathComponent("config.json"))
    let record = "44444444-4444-4444-8444-444444444444", cleared = "55555555-5555-4555-8555-555555555555"
    try put(#"{"sessionId":"local_\#(record)","cliSessionId":"\#(a)","priorCliSessionIds":["\#(cleared)"]}"#, current.appendingPathComponent("local_1.json"))
    try put(#"{"sessionId":"local_\#(record)","cliSessionId":"\#(b)"}"#, other.appendingPathComponent("local_2.json"))
    func link(_ id: String) -> String? { (try? DesktopApp.link(for: id, support: app))?.absoluteString }
    check(link(a) == "claude://resume?session=\(record)", "a session the app lists opens by the app's own ID")
    check(link(b) == "claude://resume?session=\(b)" && link(c) == "claude://resume?session=\(c)", "other sessions open by session ID")
    check(link(cleared) == nil && link("x&y=1") == nil, "cleared and bad IDs are refused")

    let odd = temp.appendingPathComponent("it's $(touch pwned) dir")
    try fm.createDirectory(at: odd, withIntermediateDirectories: true)
    let sh = Process(); sh.executableURL = URL(fileURLWithPath: "/bin/zsh"); let pipe = Pipe(); sh.standardOutput = pipe
    sh.arguments = ["-c", "claude() { print -r -- \"$PWD|$*\" }; " + (try Launcher.command(.fork(a), cwd: odd.path))]
    try sh.run(); sh.waitUntilExit()
    let said = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!
    check(said.contains("it's $(touch pwned) dir|--resume \(a) --fork-session"), "folder names are quoted safely")
    check((try? Launcher.command(.resume("x; rm -rf ~"), cwd: "/tmp")) == nil, "bad session ID is refused")
    check((try? Launcher.writeScript(.new, cwd: "/no/such/dir", in: temp)) == nil, "missing folder is refused")
}
if failures > 0 { print("\(failures) failed"); exit(1) }
