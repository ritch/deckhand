import AppKit
import DeckhandCore
import SwiftUI

struct ManagerView: View {
    @EnvironmentObject var model: AppModel
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: Project?

    enum Naming: Equatable { case new, rename(Project) }

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 210)
        } content: {
            sessionList.navigationSplitViewColumnWidth(min: 300, ideal: 420)
        } detail: {
            if model.selection.count == 1, let s = model.snapshot.sessions.first(where: { model.selection.contains($0.id) }) {
                SessionDetail(session: s).id(s.id)
            } else if model.selection.count > 1 {
                let picked = model.snapshot.sessions.filter { model.selection.contains($0.id) }
                ModelSpendView(title: "\(picked.count) selected sessions", sessions: picked)
            } else {
                ModelSpendView(title: scope, sessions: model.searched)
            }
        }
        .alert(naming == .new ? "New project" : "Rename project", isPresented: .init(
            get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button(naming == .new ? "Create" : "Rename") {
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                if case .rename(let p) = naming { model.rename(p, to: n) } else { model.addProject(n) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete project", role: .destructive) { if let p = deleting { model.delete(p) } }
        } message: { Text("Its sessions and notes are kept and become unsorted.") }
    }

    private var scope: String {
        var name = "All sessions"
        if model.filter == .unsorted { name = "Unsorted" }
        if case .project(let id) = model.filter { name = model.snapshot.projects.first { $0.id == id }?.name ?? name }
        return model.search.isEmpty ? name : "\(name) matching “\(model.search)”"
    }

    private var sidebar: some View {
        List(selection: .init(get: { model.filter }, set: { model.filter = $0; model.selection = [] })) {
            row("All sessions", "tray.full", .all)
            row("Unsorted", "tray", .unsorted).dropDestination(for: String.self) { ids, _ in drop(ids, nil) }
            Section("Projects") {
                ForEach(model.snapshot.projects) { p in
                    row(p.name, "folder", .project(p.id))
                        .dropDestination(for: String.self) { ids, _ in drop(ids, p.id) }
                        .contextMenu {
                            Button("Rename…") { name = p.name; naming = .rename(p) }
                            Button("Delete…", role: .destructive) { deleting = p }
                        }
                }
                Button { name = ""; naming = .new } label: { Label("New project", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) { VStack(alignment: .leading) { StatusLines() }.padding(10) }
    }

    private func row(_ title: String, _ icon: String, _ filter: Filter) -> some View {
        HStack {
            Label(title, systemImage: icon).lineLimit(1)
            Spacer()
            Text(dollars(model.sessions(in: filter).reduce(0) { $0 + $1.cost }))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .tag(filter)
    }

    /// Dragging one of several selected sessions moves all of them.
    private func drop(_ ids: [String], _ project: Int64?) -> Bool {
        let dragged = Set(ids)
        model.assign(dragged.isSubset(of: model.selection) ? model.selection : dragged, to: project)
        return true
    }

    private var sessionList: some View {
        let visible = model.visible
        return List(selection: $model.selection) {
            ForEach(visible) { s in SessionRow(session: s, active: model.isActive(s), cost: model.shownCost(s), of: model.modelFilter == nil ? nil : s.models.reduce(0) { $0 + model.period.cost($1) }).tag(s.id).draggable(s.id) }
        }
        .contextMenu(forSelectionType: String.self) { ids in menu(ids) } primaryAction: { ids in
            if ids.count == 1, let s = visible.first(where: { ids.contains($0.id) }), s.path != nil { model.openInApp(s) }
        }
        .overlay {
            if visible.isEmpty {
                if !model.search.isEmpty { ContentUnavailableView.search(text: model.search) }
                else { ContentUnavailableView("No sessions here", systemImage: "tray", description: Text("Drag sessions onto a project to sort them.")) }
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Titles, notes, folders, branches")
        .navigationTitle("Deckhand")
        .navigationSubtitle("\(visible.count) sessions, \(dollars(visible.reduce(0) { $0 + model.shownCost($1) }))\(model.modelFilter.map { " on \(modelName($0)), \(model.period.rawValue.lowercased())" } ?? "")")
        .toolbar {
            Button { model.selection = [] } label: { Label("Spending by model", systemImage: "chart.bar.xaxis") }.help("Show spending by model")
            Picker("Model", selection: $model.modelFilter) {
                Text("All models").tag(String?.none)
                ForEach(model.allModels, id: \.self) { Text(modelName($0)).tag(String?.some($0)) }
            }
            Picker("Sort", selection: $model.sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) } }
            Button { model.newSession() } label: { Label("New session", systemImage: "plus") }.help("New session")
        }
    }

    @ViewBuilder private func menu(_ ids: Set<String>) -> some View {
        if ids.count == 1, let s = model.snapshot.sessions.first(where: { ids.contains($0.id) }), s.path != nil {
            Button("Open in Claude app") { model.openInApp(s) }
            Button("Open in terminal") { model.open(s) }
            Button("Fork in terminal") { model.open(s, fork: true) }
            Divider()
        }
        if !ids.isEmpty {
            Menu("Move to project") { targets { model.assign(ids, to: $0) } }
            Menu("Move all from this folder") { targets { model.assign(model.sameFolder(as: ids), to: $0) } }
        }
    }

    @ViewBuilder private func targets(_ move: @escaping (Int64?) -> Void) -> some View {
        ForEach(model.snapshot.projects) { p in Button(p.name) { move(p.id) } }
        Divider()
        Button("Unsorted") { move(nil) }
    }
}

struct SessionRow: View {
    let session: Session, active: Bool, cost: Double, of: Double?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ActivityDot(active: active)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).lineLimit(1)
                HStack(spacing: 4) {
                    Text(session.lastActivity, format: .relative(presentation: .named))
                    if let cwd = session.cwd { Text("· " + (cwd as NSString).lastPathComponent).lineLimit(1) }
                    if !session.note.isEmpty { Image(systemName: "note.text").accessibilityLabel("Has a note") }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text(modelSummary(session)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(session.models.map { "\(modelName($0.model)) \(dollars($0.total))" }.joined(separator: "\n"))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(dollars(cost)).monospacedDigit()
                if let of, of - cost >= 0.01 {
                    Text("of \(dollars(of))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

struct SessionDetail: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    @State private var note: String

    init(session: Session) {
        self.session = session
        _note = State(initialValue: session.note)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(session.title).font(.title2.weight(.medium)).textSelection(.enabled)
                HStack {
                    Button("Open") { model.openInApp(session) }.buttonStyle(.borderedProminent)
                        .help("Open in the Claude app. An archived session is unarchived.")
                    Button("Terminal") { model.open(session) }.help("Open in terminal")
                    Button("Fork") { model.open(session, fork: true) }.help("Continue in a copy in the terminal and keep the original")
                    Button("Copy command") { model.copyCommand(session) }
                }
                .disabled(session.path == nil)
                if session.path == nil {
                    Text("Claude Code has deleted this transcript, so it can't be reopened. Its cost and note are kept.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Picker("Project", selection: .init(get: { session.projectID }, set: { model.assign([session.id], to: $0) })) {
                    Text("Unsorted").tag(Int64?.none)
                    ForEach(model.snapshot.projects) { Text($0.name).tag(Int64?.some($0.id)) }
                }
                .fixedSize()
                GroupBox("Estimated cost") {
                    VStack(spacing: 6) {
                        line("Main agent", session.mainCost)
                        line("Subagents", session.subagentCost)
                        Divider()
                        line("Total", session.cost).fontWeight(.medium)
                        Divider()
                        ForEach(session.models, id: \.model) { line(modelName($0.model), $0.total).foregroundStyle(.secondary) }
                    }
                    .padding(6)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Note").font(.headline)
                    TextEditor(text: $note).font(.body).frame(minHeight: 120).padding(6)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                        .onChange(of: note) { _, new in model.setNote(new, for: session.id) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let cwd = session.cwd { Label(cwd, systemImage: "folder") }
                    if let b = session.branch { Label(b, systemImage: "arrow.triangle.branch") }
                }
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func line(_ name: String, _ v: Double) -> some View {
        HStack { Text(name); Spacer(); Text(dollars(v)).monospacedDigit() }
    }
}
