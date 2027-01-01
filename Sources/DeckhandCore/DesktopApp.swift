import Foundation

/// Links that open a session in the Claude desktop app. Anthropic documents `claude --desktop --resume <id>`
/// (Claude Code 2.1.285 or later) but not the `claude://` link, so an app update can change it.
public enum DesktopApp {
    /// `support` is the app's folder, ~/Library/Application Support/Claude.
    public static func link(for session: String, support: URL) throws -> URL {
        guard UUID(uuidString: session) != nil else { throw StoreError(message: "Not a session ID: \(session)") }
        var target = session
        if let record = try record(of: session, support: support) { target = record }
        return URL(string: "claude://resume?session=\(target)")!
    }

    /// The app's own ID for a session it already lists. Linking to that ID shows the session and never imports a copy.
    /// Nil for a session the app doesn't list under the current account and organization: it then imports it.
    private static func record(of session: String, support: URL) throws -> String? {
        guard let config = json(support.appendingPathComponent("config.json")),
              let account = config["lastKnownAccountUuid"] as? String, let org = config["lastActiveOrgUuid"] as? String else { return nil }
        let folder = support.appendingPathComponent("claude-code-sessions/\(account)/\(org)")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var wasCleared = false
        for file in files where file.pathExtension == "json" {
            guard let o = json(file), let id = o["sessionId"] as? String, id.hasPrefix("local_") else { continue }
            let uuid = String(id.dropFirst(6))
            if o["cliSessionId"] as? String == session, UUID(uuidString: uuid) != nil { return uuid }
            if (o["priorCliSessionIds"] as? [String])?.contains(session) == true { wasCleared = true }
        }
        if wasCleared {
            throw StoreError(message: "This is the part of a Claude app session from before /clear, which the app can't show. Use Open in terminal.")
        }
        return nil
    }

    private static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
