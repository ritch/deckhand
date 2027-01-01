import DeckhandCore
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LeverageView(days: model.snapshot.activity)
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text("Cost today").foregroundStyle(.secondary)
                Spacer()
                Text(dollars(model.snapshot.today)).font(.title2.weight(.medium)).monospacedDigit()
            }
            HStack {
                Text("7 days \(dollars(model.snapshot.last7Days))")
                Spacer()
                Text("This month \(dollars(model.snapshot.month))")
            }
            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            let today = spend(model.snapshot.sessions, .today)
            VStack(spacing: 6) {
                ForEach(today.prefix(3), id: \.model) { m in
                    ModelBar(name: modelName(m.model), cost: m.cost, share: m.cost / max(model.snapshot.today, 0.001),
                             length: m.cost / max(today[0].cost, 0.001))
                }
                if today.count > 3 {
                    Text("and \(today.count - 3) more, \(dollars(today.dropFirst(3).reduce(0) { $0 + $1.cost }))")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.callout)
            StatusLines()
            Divider()
            if model.recent.isEmpty { Text("No sessions yet").foregroundStyle(.secondary) }
            ForEach(model.recent) { s in
                Button {
                    model.filter = .all; model.search = ""; model.modelFilter = nil; model.selection = [s.id]
                    openWindow(id: "manager")
                } label: {
                    HStack(spacing: 8) {
                        ActivityDot(active: model.isActive(s))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).lineLimit(1)
                            Text(modelSummary(s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        Text(dollars(s.cost)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider()
            HStack {
                Button("New session…") { model.newSession() }
                Button("Open manager") { openWindow(id: "manager") }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            Text("Estimated at API list prices").font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 330)
    }
}

struct ActivityDot: View {
    let active: Bool
    var body: some View {
        Circle().fill(active ? Color.green : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
            .help(active ? "Replied in the last 2 minutes" : "Idle")
            .accessibilityLabel(active ? "Active" : "Idle")
    }
}

/// First-scan progress, errors and models with no known price.
struct StatusLines: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let p = model.progress { ProgressView("Reading sessions", value: p).font(.caption) }
        if !model.snapshot.unpricedModels.isEmpty {
            Label("Not counted, price unknown: \(model.snapshot.unpricedModels.joined(separator: ", "))",
                  systemImage: "exclamationmark.triangle").font(.caption)
        }
        if let e = model.error {
            HStack(alignment: .top) {
                Label(e, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                Spacer()
                Button("Dismiss") { model.error = nil }.controlSize(.small)
            }
        }
    }
}
