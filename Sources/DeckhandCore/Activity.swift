import Foundation

/// One day of agent time and your time.
public struct DayActivity: Identifiable, Equatable {
    public let start: Date, end: Date
    public var agentHours = 0.0, humanHours = 0.0
    /// Average number of agents working in each half hour.
    public var agents: [Double]
    /// Share of each half hour you were at it, 0 to 1.
    public var you: [Double]
    public var id: Date { start }
    /// Agent hours per human hour. Nil on a day without you.
    public var ratio: Double? { humanHours > 0 ? agentHours / humanHours : nil }
}

/// The rules behind "agent hours per human hour". They are judgement calls: change them here.
public enum Activity {
    /// A single step counts for at most this long, so a permission prompt left overnight is not 8 hours of work.
    public static let longestStepMs: Int64 = 10 * 60_000
    /// Messages at most this far apart count as one stretch of your time.
    public static let joinMs: Int64 = 15 * 60_000
    /// Reading and typing time counted before a message that starts a new stretch.
    public static let leadMs: Int64 = 5 * 60_000
    static let binMs: Int64 = 30 * 60_000
    public static var binSeconds: Double { Double(binMs) / 1000 }

    /// Stretches of your time. `messages` must be sorted.
    static func stretches(_ messages: [Int64]) -> [WorkSpan] {
        var out: [WorkSpan] = []
        for ms in messages {
            if let last = out.last, ms - last.end <= joinMs { out[out.count - 1].end = ms }
            else { out.append(WorkSpan(start: ms - leadMs, end: ms)) }
        }
        return out
    }

    /// `starts` holds the first moment of each day, plus the end of the last one.
    static func days(starts: [Date], work: [WorkSpan], human: [Int64]) -> [DayActivity] {
        let edges = starts.map { Int64($0.timeIntervalSince1970 * 1000) }
        let mine = stretches(human)
        return (0..<max(0, edges.count - 1)).map { i in
            let a = edges[i], b = edges[i + 1], bins = Int((b - a + binMs - 1) / binMs)
            func fill(_ spans: [WorkSpan]) -> (hours: Double, bins: [Double]) {
                var total: Int64 = 0, out = [Double](repeating: 0, count: bins)
                for s in spans {
                    var from = max(s.start, a); let to = min(s.end, b)
                    guard from < to else { continue }
                    total += to - from
                    while from < to {
                        let bin = Int((from - a) / binMs), next = min(to, a + Int64(bin + 1) * binMs)
                        out[bin] += Double(next - from) / Double(binMs)
                        from = next
                    }
                }
                return (Double(total) / 3_600_000, out)
            }
            let agents = fill(work), you = fill(mine)
            return DayActivity(start: starts[i], end: starts[i + 1], agentHours: agents.hours, humanHours: you.hours,
                               agents: agents.bins, you: you.bins)
        }
    }
}
