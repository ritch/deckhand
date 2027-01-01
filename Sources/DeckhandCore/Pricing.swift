import Foundation

/// Token counts for one API response.
public struct Usage: Equatable {
    public var input = 0, output = 0, cacheRead = 0, cacheWrite5m = 0, cacheWrite1h = 0
    public var webSearches = 0
    public var fast = false, usRegion = false
    public init() {}
}

/// API list prices in dollars per million tokens, from
/// https://platform.claude.com/docs/en/about-claude/pricing (checked 2026-12-29).
/// These are estimates: on a subscription they are not what you are billed.
public enum Pricing {
    struct Rate { let input, output, cacheRead: Double }

    static let rates: [String: Rate] = [
        "fable-5-2": Rate(input: 8, output: 40, cacheRead: 0.20),
        "mythos-5-2": Rate(input: 8, output: 40, cacheRead: 0.20),
        "fable-5-1": Rate(input: 10, output: 50, cacheRead: 0.25),
        "mythos-5-1": Rate(input: 10, output: 50, cacheRead: 0.25),
        "fable-5": Rate(input: 10, output: 50, cacheRead: 1),
        "mythos-5": Rate(input: 10, output: 50, cacheRead: 1),
        "opus-5-6": Rate(input: 4, output: 20, cacheRead: 0.20),
        "opus-5-5": Rate(input: 4, output: 20, cacheRead: 0.20),
        "opus-5": Rate(input: 5, output: 25, cacheRead: 0.50),
        "opus-4-8": Rate(input: 5, output: 25, cacheRead: 0.50),
        "opus-4-7": Rate(input: 5, output: 25, cacheRead: 0.50),
        "opus-4-6": Rate(input: 5, output: 25, cacheRead: 0.50),
        "opus-4-5": Rate(input: 5, output: 25, cacheRead: 0.50),
        "opus-4-1": Rate(input: 15, output: 75, cacheRead: 1.50),
        "opus-4": Rate(input: 15, output: 75, cacheRead: 1.50),
        "sonnet-5-6": Rate(input: 2, output: 10, cacheRead: 0.10),
        "sonnet-5-5": Rate(input: 2, output: 10, cacheRead: 0.10),
        "sonnet-5": Rate(input: 2, output: 10, cacheRead: 0.20),
        "sonnet-4-6": Rate(input: 3, output: 15, cacheRead: 0.30),
        "sonnet-4-5": Rate(input: 3, output: 15, cacheRead: 0.30),
        "sonnet-4": Rate(input: 3, output: 15, cacheRead: 0.30),
        "haiku-5-5": Rate(input: 0.10, output: 0.50, cacheRead: 0.01),
        "haiku-4-5": Rate(input: 1, output: 5, cacheRead: 0.10),
    ]

    /// "claude-haiku-4-5-20251001" becomes "haiku-4-5".
    public static func family(_ model: String) -> String {
        var name = model
        if let r = name.range(of: "claude-") { name = String(name[r.upperBound...]) }
        if let i = name.firstIndex(where: { $0 == "@" || $0 == "[" }) { name = String(name[..<i]) }
        let parts = name.split(separator: "-")
        if let last = parts.last, last.count == 8, Int(last) != nil { name = parts.dropLast().joined(separator: "-") }
        return name
    }

    /// Returns nil for a model that is not in the table, so it is reported and never guessed.
    public static func cost(model: String, usage u: Usage) -> Double? {
        let family = family(model)
        guard let r = rates[family] else { return nil }
        var tokens = Double(u.input) * r.input
        tokens += Double(u.output) * r.output
        tokens += Double(u.cacheRead) * r.cacheRead
        tokens += Double(u.cacheWrite5m) * r.input * 1.25
        tokens += Double(u.cacheWrite1h) * r.input * 2
        var dollars = tokens / 1_000_000
        let prompt = u.input + u.cacheRead + u.cacheWrite5m + u.cacheWrite1h
        if family == "haiku-5-5" && prompt > 100_000 { dollars *= 5 }
        if u.fast { dollars *= 2 }
        if u.usRegion { dollars *= 1.1 }
        return dollars + Double(u.webSearches) * 0.01
    }
}
