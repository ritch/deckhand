import Foundation

/// Builds the shell script that a terminal runs to open a session.
public enum Launcher {
    public enum Action { case resume(String), fork(String), new }

    public static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    public static func command(_ action: Action, cwd: String) throws -> String {
        let claude: String
        switch action {
        case .new: claude = "claude"
        case .resume(let id): claude = "claude --resume " + (try checked(id))
        case .fork(let id): claude = "claude --resume " + (try checked(id)) + " --fork-session"
        }
        return "cd \(quote(cwd)) && \(claude)"
    }

    private static func checked(_ id: String) throws -> String {
        guard UUID(uuidString: id) != nil else { throw StoreError(message: "Unexpected session ID: \(id)") }
        return id
    }

    /// Terminal and iTerm both run a .command file without needing Automation permission.
    public static func writeScript(_ action: Action, cwd: String, in folder: URL) throws -> URL {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            throw StoreError(message: "The session's folder no longer exists: \(cwd)")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("open-\(UUID().uuidString).command")
        let script = "#!/bin/zsh -il\nrm -f -- \"$0\"\n\(try command(action, cwd: cwd))\n"
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}
