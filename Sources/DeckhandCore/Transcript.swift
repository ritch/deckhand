import Foundation

/// The only code that knows the transcript format. Claude Code documents that
/// format as internal, so a release can break it: keep every assumption here.
public struct ResponseRow {
    public var key: String, sessionID: String, timestamp: Double, model: String
    public var usage: Usage, cost: Double?, isSubagent: Bool
}

/// Time an agent spent on one step, in epoch milliseconds.
public struct WorkSpan: Hashable { public var start: Int64, end: Int64 }

/// Where the last scan stopped in a file, so a step that crosses two scans is still measured.
struct Resume {
    var lastMs: Int64 = 0
    /// Calls that wait for you or for another agent, which has its own transcript.
    var waiting: Set<String> = []
}

public struct ParsedFile {
    public var path = "", sessionID = "", isSubagent = false
    public var rows: [ResponseRow] = []
    public var customTitle: String?, aiTitle: String?, firstPrompt: String?
    public var cwd: String?, branch: String?
    public var endOffset: UInt64 = 0
    public var work: [WorkSpan] = [], humanMs: [Int64] = []
    var resume = Resume()
    var lastCwd: String?
}

enum Transcript {
    private static let usageMark = Array(#""usage""#.utf8)
    private static let assistantMark = Array(#""assistant""#.utf8)
    private static let userMark = Array(#""type":"user""#.utf8)
    private static let queuedMark = Array(#""queued_command""#.utf8)
    private static let titleMark = Array(#"-title""#.utf8)

    /// memmem, because Data.range(of:) is about 20 times slower on gigabytes of transcripts.
    private static func has(_ line: UnsafeRawBufferPointer, _ mark: [UInt8]) -> Bool {
        memmem(line.baseAddress!, line.count, mark, mark.count) != nil
    }

    /// Reads whole lines from `offset`. An unfinished last line is left for the next scan.
    static func parse(url: URL, from offset: UInt64, resume: Resume = Resume()) throws -> ParsedFile {
        var out = ParsedFile()
        out.resume = resume
        out.path = url.path
        out.isSubagent = url.path.contains("/subagents/")
        out.sessionID = sessionID(for: url)
        out.endOffset = offset
        let folder = url.deletingLastPathComponent().lastPathComponent

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        var carry = Data()
        while true {
            let more: Bool = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty else { return false }
                carry.append(chunk)
                var used = 0
                carry.withUnsafeBytes { bytes in
                    let base = bytes.baseAddress!
                    while used < bytes.count, let newline = memchr(base + used, 10, bytes.count - used) {
                        let end = base.distance(to: UnsafeRawPointer(newline))
                        if end > used { read(line: UnsafeRawBufferPointer(rebasing: bytes[used..<end]), folder: folder, into: &out) }
                        used = end + 1
                    }
                }
                out.endOffset += UInt64(used)
                carry = Data(carry.dropFirst(used))
                return true
            }
            if !more { break }
        }
        return out
    }

    /// Main: <project>/<session>.jsonl. Subagent: <project>/<session>/subagents/....jsonl
    static func sessionID(for url: URL) -> String {
        let parts = url.pathComponents
        if let i = parts.firstIndex(of: "subagents"), i > 0 { return parts[i - 1] }
        return url.deletingPathExtension().lastPathComponent
    }

    /// Claude Code names a project folder after its path, with "-" for other characters.
    static func folderName(for cwd: String) -> String {
        String(cwd.unicodeScalars.map { s in
            s.isASCII && (("a"..."z").contains(s) || ("A"..."Z").contains(s) || ("0"..."9").contains(s)) ? Character(s) : "-"
        })
    }

    private static func read(line: UnsafeRawBufferPointer, folder: String, into out: inout ParsedFile) {
        let isResponse = has(line, usageMark) && has(line, assistantMark)
        let isUser = has(line, userMark)
        let isQueued = !out.isSubagent && has(line, queuedMark)
        let isTitle = line.count < 4096 && has(line, titleMark)
        guard isResponse || isUser || isQueued || isTitle,
              let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              let type = o["type"] as? String else { return }

        if let cwd = o["cwd"] as? String, cwd != out.lastCwd {
            out.lastCwd = cwd
            if out.cwd == nil || folderName(for: cwd) == folder { out.cwd = cwd }
        }
        if let branch = o["gitBranch"] as? String, !branch.isEmpty { out.branch = branch }

        switch type {
        case "custom-title": out.customTitle = o["customTitle"] as? String ?? out.customTitle
        case "ai-title": out.aiTitle = o["aiTitle"] as? String ?? out.aiTitle
        case "user":
            if !out.isSubagent, out.firstPrompt == nil, o["isMeta"] as? Bool != true { out.firstPrompt = prompt(o) }
            activity(o, type: type, into: &out)
        case "assistant":
            if let row = response(o, file: out) { out.rows.append(row) }
            activity(o, type: type, into: &out)
        case "attachment":
            // A prompt you sent while Claude was still working.
            if let a = o["attachment"] as? [String: Any], a["type"] as? String == "queued_command", isHuman(a) {
                out.humanMs.append(epochMs(o["timestamp"] as? String ?? ""))
            }
        default: break
        }
    }

    private static let waitingTools: Set = ["Agent", "Task", "Workflow", "AskUserQuestion", "ExitPlanMode"]

    private static func isHuman(_ o: [String: Any]) -> Bool {
        (o["origin"] as? [String: Any])?["kind"] as? String == "human"
    }

    /// An agent is working between one entry and the next, unless the next is a new prompt (it was idle)
    /// or the result of a call that waited for you or for another agent.
    private static func activity(_ o: [String: Any], type: String, into out: inout ParsedFile) {
        let now = epochMs(o["timestamp"] as? String ?? "")
        guard now > 0 else { return }
        let blocks = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        var isWork = type == "assistant"
        if isWork {
            for b in blocks where b["type"] as? String == "tool_use" {
                if let id = b["id"] as? String, let name = b["name"] as? String, waitingTools.contains(name) { out.resume.waiting.insert(id) }
            }
        } else {
            let results = blocks.filter { $0["type"] as? String == "tool_result" }.compactMap { $0["tool_use_id"] as? String }
            isWork = !results.isEmpty
            for id in results where out.resume.waiting.remove(id) != nil { isWork = false }
            let answered = (o["toolUseResult"] as? [String: Any])?["answers"] != nil
            if !out.isSubagent, answered || (results.isEmpty && isHuman(o)) { out.humanMs.append(now) }
        }
        let last = out.resume.lastMs
        if isWork, last > 0, now > last { out.work.append(WorkSpan(start: last, end: min(now, last + Activity.longestStepMs))) }
        out.resume.lastMs = max(last, now)
    }

    private static func prompt(_ o: [String: Any]) -> String? {
        guard let message = o["message"] as? [String: Any] else { return nil }
        var text = message["content"] as? String
        if let blocks = message["content"] as? [[String: Any]] {
            text = blocks.compactMap { $0["text"] as? String }.first { !$0.hasPrefix("<") }
        }
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !t.hasPrefix("<") else { return nil }
        return String(t.prefix(200))
    }

    private static func response(_ o: [String: Any], file: ParsedFile) -> ResponseRow? {
        guard let m = o["message"] as? [String: Any], let u = m["usage"] as? [String: Any],
              let model = m["model"] as? String, model != "<synthetic>" else { return nil }
        func int(_ d: [String: Any]?, _ k: String) -> Int { (d?[k] as? NSNumber)?.intValue ?? 0 }
        var usage = Usage()
        usage.input = int(u, "input_tokens")
        usage.output = int(u, "output_tokens")
        usage.cacheRead = int(u, "cache_read_input_tokens")
        usage.cacheWrite1h = int(u["cache_creation"] as? [String: Any], "ephemeral_1h_input_tokens")
        usage.cacheWrite5m = max(0, int(u, "cache_creation_input_tokens") - usage.cacheWrite1h)
        usage.webSearches = int(u["server_tool_use"] as? [String: Any], "web_search_requests")
        usage.fast = u["speed"] as? String == "fast"
        usage.usRegion = u["inference_geo"] as? String == "us"
        let key: String
        if let id = m["id"] as? String { key = id + "|" + (o["requestId"] as? String ?? "") }
        else if let uuid = o["uuid"] as? String { key = uuid }
        else { return nil }
        return ResponseRow(key: key, sessionID: o["sessionId"] as? String ?? file.sessionID,
                           timestamp: epoch(o["timestamp"] as? String ?? ""), model: model, usage: usage,
                           cost: Pricing.cost(model: model, usage: usage), isSubagent: file.isSubagent)
    }

    static func epochMs(_ s: String) -> Int64 {
        let seconds = Int64(epoch(s))
        guard seconds > 0, let dot = s.lastIndex(of: ".") else { return seconds * 1000 }
        let digits = s[s.index(after: dot)...].prefix { $0.isNumber }.prefix(3)
        return seconds * 1000 + (Int64(digits + String(repeating: "0", count: 3 - digits.count)) ?? 0)
    }

    /// Fast parse of "2026-12-30T01:02:03.456Z".
    static func epoch(_ s: String) -> Double {
        let n = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard n.count >= 6 else { return 0 }
        var t = tm()
        t.tm_year = Int32(n[0] - 1900); t.tm_mon = Int32(n[1] - 1); t.tm_mday = Int32(n[2])
        t.tm_hour = Int32(n[3]); t.tm_min = Int32(n[4]); t.tm_sec = Int32(n[5])
        return Double(timegm(&t))
    }
}
