import Foundation

/// Brings the store up to date with the transcripts. Reads only what was appended since last time.
/// Call `scan` from one queue at a time.
public final class SessionScanner: @unchecked Sendable {
    private let store: Store, projects: URL, desktopSessions: URL?
    private var desktopSeen: [String: Date] = [:]

    public init(store: Store, projects: URL, desktopSessions: URL?) {
        self.store = store
        self.projects = projects
        self.desktopSessions = desktopSessions
    }

    private struct Job { let url: URL, size: Int64, mtime: Double, created: Date, offset: UInt64, resume: Resume }

    /// Returns files that could not be read.
    @discardableResult
    public func scan(progress: ((Double) -> Void)? = nil) throws -> [String] {
        let known = try store.fileStates()
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .creationDateKey, .isRegularFileKey]
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: projects.path, isDirectory: &isDir), isDir.boolValue,
              let walker = FileManager.default.enumerator(at: projects, includingPropertiesForKeys: keys) else {
            throw StoreError(message: "No Claude Code sessions folder at \(projects.path)")
        }
        var seen = Set<String>(), jobs: [Job] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            seen.insert(url.path)
            let size = Int64(v.fileSize ?? 0), mtime = v.contentModificationDate?.timeIntervalSince1970 ?? 0
            let old = known[url.path]
            if let old, old.size == size, old.mtime == mtime { continue }
            let offset = old.map { size >= $0.offset ? UInt64($0.offset) : 0 } ?? 0
            jobs.append(Job(url: url, size: size, mtime: mtime, created: v.creationDate ?? .distantPast, offset: offset,
                            resume: offset > 0 ? old?.resume ?? Resume() : Resume()))
        }
        try store.forget(paths: known.keys.filter { !seen.contains($0) })

        // Oldest first, so a response copied into a fork counts for the original session.
        jobs.sort { ($0.created, $0.url.path) < ($1.created, $1.url.path) }
        var failed: [String] = []
        let batch = 64
        for start in stride(from: 0, to: jobs.count, by: batch) {
            let slice = Array(jobs[start..<min(start + batch, jobs.count)])
            var parsed = [ParsedFile?](repeating: nil, count: slice.count)
            let lock = NSLock()
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 4
            // At .utility macOS throttles this to about 9% CPU, and a first scan takes minutes.
            queue.qualityOfService = .userInitiated
            for (i, job) in slice.enumerated() {
                queue.addOperation {
                    let result = try? Transcript.parse(url: job.url, from: job.offset, resume: job.resume)
                    lock.lock(); parsed[i] = result; lock.unlock()
                }
            }
            queue.waitUntilAllOperationsAreFinished()
            for (job, result) in zip(slice, parsed) {
                if let result { try store.save(result, size: job.size, mtime: job.mtime) } else { failed.append(job.url.path) }
            }
            progress?(Double(min(start + batch, jobs.count)) / Double(jobs.count))
        }
        try store.saveDesktopTitles(desktopTitles())
        return failed
    }

    /// Titles set in the Claude desktop app. Its files are undocumented, so failure here is harmless.
    private func desktopTitles() -> [String: String] {
        guard let desktopSessions, let walker = FileManager.default.enumerator(
            at: desktopSessions, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [:] }
        var out: [String: String] = [:]
        for case let url as URL in walker where url.pathExtension == "json" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, desktopSeen[url.path] == modified { continue }
            desktopSeen[url.path] = modified
            guard let data = try? Data(contentsOf: url),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = o["cliSessionId"] as? String, let title = o["title"] as? String, !title.isEmpty else { continue }
            out[id] = title
        }
        return out
    }
}
