import AppKit
import DeckhandCore
import SwiftUI

enum Filter: Hashable { case all, unsorted, project(Int64) }
enum Sort: String, CaseIterable { case recent = "Recent", cost = "Cost", title = "Title" }

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var snapshot = Snapshot()
    @Published var progress: Double?
    @Published var hasScanned = false
    @Published var error: String?
    @Published var filter: Filter? = .all
    @Published var sort = Sort.recent
    @Published var period = Period.month
    /// Lists only sessions that used this model in the chosen period, with what they spent on it.
    @Published var modelFilter: String?
    @Published var search = ""
    @Published var selection = Set<String>()

    private let home: URL, support: URL
    private var store: Store?
    private var scanner: SessionScanner?
    private var scanning = false
    private var edits = 0
    private let work = DispatchQueue(label: "deckhand.scan", qos: .userInitiated)
    private var timer: Timer?

    private init() {
        let fm = FileManager.default
        support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        home = ProcessInfo.processInfo.environment["DECKHAND_HOME"].map { URL(fileURLWithPath: $0) }
            ?? support.appendingPathComponent("Deckhand")
        let claude = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        do {
            try fm.createDirectory(at: home, withIntermediateDirectories: true)
            let store = try Store(path: home.appendingPathComponent("deckhand.sqlite").path)
            self.store = store
            scanner = SessionScanner(store: store, projects: claude.appendingPathComponent("projects"),
                              desktopSessions: support.appendingPathComponent("Claude/claude-code-sessions"))
            snapshot = try store.snapshot()
        } catch { self.error = error.localizedDescription }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task { @MainActor in AppModel.shared.refresh() }
        }
    }

    func refresh() {
        guard !scanning, let store, let scanner else { return }
        scanning = true
        let first = !hasScanned
        let editsBefore = edits
        work.async {
            let result = Result { () -> (Snapshot, [String]) in
                let failed = try scanner.scan { p in
                    if first { DispatchQueue.main.async { self.progress = p < 1 ? p : nil } }
                }
                return (try store.snapshot(), failed)
            }
            DispatchQueue.main.async {
                self.scanning = false
                self.hasScanned = true
                self.progress = nil
                switch result {
                case .success(let (fresh, failed)):
                    // An edit made during the scan may be missing from it, so scan again at once.
                    if self.edits == editsBefore { self.snapshot = fresh } else { self.refresh() }
                    if !failed.isEmpty { self.error = "\(failed.count) transcripts could not be read, so costs may be low." }
                case .failure(let e): self.error = e.localizedDescription
                }
            }
        }
    }

    /// Saves an edit, then shows it. A full reload takes about half a second, too slow for typing.
    private func edit(_ save: (Store) throws -> Void, show: () -> Void) {
        guard let store else { return }
        edits += 1
        do { try save(store); show() } catch { self.error = error.localizedDescription }
    }

    private func updateSessions(where match: (Session) -> Bool, _ change: (inout Session) -> Void) {
        for i in snapshot.sessions.indices where match(snapshot.sessions[i]) { change(&snapshot.sessions[i]) }
    }

    private func sortProjects() {
        snapshot.projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Lists

    func isActive(_ s: Session) -> Bool { s.lastActivity.timeIntervalSinceNow > -120 }
    var recent: [Session] { Array(snapshot.sessions.sorted { $0.lastActivity > $1.lastActivity }.prefix(5)) }

    func sessions(in filter: Filter?) -> [Session] {
        snapshot.sessions.filter {
            switch filter {
            case .project(let id): return $0.projectID == id
            case .unsorted: return $0.projectID == nil
            default: return true
            }
        }
    }

    /// A session's cost. With a model filter, what it spent on that model in the chosen period.
    func shownCost(_ s: Session) -> Double {
        guard let m = modelFilter else { return s.cost }
        return s.models.first { $0.model == m }.map(period.cost) ?? 0
    }

    var allModels: [String] { spend(snapshot.sessions, .all).map(\.model) }

    /// The sidebar choice and search, before the model filter.
    var searched: [Session] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return sessions(in: filter).filter { s in
            q.isEmpty || [s.title, s.note, s.cwd ?? "", s.branch ?? ""].contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    var visible: [Session] {
        let list = modelFilter == nil ? searched : searched.filter { shownCost($0) > 0 }
        switch sort {
        case .recent: return list.sorted { $0.lastActivity > $1.lastActivity }
        case .cost: return list.sorted { shownCost($0) > shownCost($1) }
        case .title: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    // MARK: Actions

    func addProject(_ name: String) {
        var id: Int64 = 0
        edit { id = try $0.addProject(name) } show: {
            snapshot.projects.append(Project(id: id, name: name)); sortProjects(); filter = .project(id)
        }
    }
    func rename(_ p: Project, to name: String) {
        edit { try $0.renameProject(p.id, to: name) } show: {
            if let i = snapshot.projects.firstIndex(where: { $0.id == p.id }) { snapshot.projects[i].name = name }
            sortProjects()
        }
    }
    func delete(_ p: Project) {
        edit { try $0.deleteProject(p.id) } show: {
            if filter == .project(p.id) { filter = .all }
            snapshot.projects.removeAll { $0.id == p.id }
            updateSessions(where: { $0.projectID == p.id }) { $0.projectID = nil }
        }
    }
    func assign(_ ids: Set<String>, to project: Int64?) {
        edit { try $0.assign(Array(ids), to: project) } show: {
            updateSessions(where: { ids.contains($0.id) }) { $0.projectID = project }
        }
    }
    func setNote(_ note: String, for id: String) {
        edit { try $0.setNote(note, for: id) } show: { updateSessions(where: { $0.id == id }) { $0.note = note } }
    }

    /// Every session that ran in the same folders as these.
    func sameFolder(as ids: Set<String>) -> Set<String> {
        let folders = Set(snapshot.sessions.filter { ids.contains($0.id) }.compactMap(\.cwd))
        return Set(snapshot.sessions.filter { $0.cwd.map(folders.contains) ?? false }.map(\.id))
    }

    func openInApp(_ s: Session) {
        do {
            let link = try DesktopApp.link(for: s.id, support: support.appendingPathComponent("Claude"))
            guard NSWorkspace.shared.urlForApplication(toOpen: link) != nil else {
                error = "The Claude app isn't installed. Use Open in terminal."; return
            }
            NSWorkspace.shared.open(link, configuration: .init()) { _, e in
                if let e { DispatchQueue.main.async { self.error = e.localizedDescription } }
            }
        } catch { self.error = error.localizedDescription }
    }

    func open(_ s: Session, fork: Bool = false) {
        guard let cwd = s.cwd else { error = "This session's folder is unknown."; return }
        launch(fork ? .fork(s.id) : .resume(s.id), cwd: cwd)
    }

    func newSession() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Start session"
        panel.message = "Choose the folder to start Claude Code in"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { launch(.new, cwd: url.path) }
    }

    func copyCommand(_ s: Session) {
        guard let cwd = s.cwd, let command = try? Launcher.command(.resume(s.id), cwd: cwd) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    private func launch(_ action: Launcher.Action, cwd: String) {
        do {
            let script = try Launcher.writeScript(action, cwd: cwd, in: home.appendingPathComponent("launch"))
            let ws = NSWorkspace.shared
            let ids = ["com.googlecode.iterm2", "com.apple.Terminal"]
            guard let app = ids.lazy.compactMap({ ws.urlForApplication(withBundleIdentifier: $0) }).first else {
                error = "No terminal app found."; return
            }
            ws.open([script], withApplicationAt: app, configuration: .init()) { _, e in
                if let e { DispatchQueue.main.async { self.error = e.localizedDescription } }
            }
        } catch { self.error = error.localizedDescription }
    }
}

func dollars(_ v: Double) -> String { v.formatted(.currency(code: "USD").precision(.fractionLength(v >= 1000 ? 0 : 2))) }
