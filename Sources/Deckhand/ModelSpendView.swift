import DeckhandCore
import SwiftUI

/// Spending by model for a set of sessions. Clicking a model lists the sessions that used it.
struct ModelSpendView: View {
    @EnvironmentObject var model: AppModel
    let title: String, sessions: [Session]

    var body: some View {
        let rows = spend(sessions, model.period)
        let total = rows.reduce(0) { $0 + $1.cost }, top = max(rows.first?.cost ?? 0, 0.001)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spending by model").font(.title2.weight(.medium))
                    Text(title).foregroundStyle(.secondary).lineLimit(1)
                }
                Picker("Period", selection: $model.period) { ForEach(Period.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden()
                Text(dollars(total)).font(.system(size: 30, weight: .semibold, design: .rounded))
                if rows.isEmpty { Text("Nothing spent in this period").foregroundStyle(.secondary) }
                VStack(spacing: 4) {
                    ForEach(rows, id: \.model) { r in
                        Button { model.modelFilter = model.modelFilter == r.model ? nil : r.model } label: {
                            ModelBar(name: modelName(r.model), cost: r.cost, share: r.cost / max(total, 0.001), length: r.cost / top)
                                .padding(8)
                                .background(model.modelFilter == r.model ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(r.sessions) sessions. Click to list them.")
                    }
                }
                .padding(.horizontal, -8)
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ModelBar: View {
    let name: String, cost: Double, share: Double, length: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                Text(percent(share)).foregroundStyle(.secondary)
                Text(dollars(cost)).frame(minWidth: 62, alignment: .trailing)
            }
            .monospacedDigit()
            GeometryReader { g in
                UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3).fill(agentBlue(scheme))
                    .frame(width: max(2, g.size.width * length))
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ModelSpend { var model: String, cost: Double, sessions: Int }

func spend(_ sessions: [Session], _ period: Period) -> [ModelSpend] {
    var out: [String: ModelSpend] = [:]
    for s in sessions {
        for m in s.models where period.cost(m) > 0 {
            out[m.model, default: ModelSpend(model: m.model, cost: 0, sessions: 0)].cost += period.cost(m)
            out[m.model]!.sessions += 1
        }
    }
    return out.values.sorted { ($1.cost, $0.model) < ($0.cost, $1.model) }
}

enum Period: String, CaseIterable {
    case today = "Today", week = "7 days", month = "This month", all = "All time"
    func cost(_ m: ModelCost) -> Double {
        switch self {
        case .today: return m.today
        case .week: return m.last7Days
        case .month: return m.month
        case .all: return m.total
        }
    }
}

/// "fable-5-2" becomes "Fable 5.2".
func modelName(_ family: String) -> String {
    let parts = family.split(separator: "-")
    guard let first = parts.first else { return family }
    return ([first.prefix(1).uppercased() + first.dropFirst()] + [parts.dropFirst().joined(separator: ".")]).filter { !$0.isEmpty }.joined(separator: " ")
}

/// The models behind a session's cost: "Fable 5.2 80%, Opus 5.6 20%". Models under 1% are counted, not named.
func modelSummary(_ s: Session) -> String {
    let big = s.models.filter { $0.total >= s.cost * 0.01 && $0.total > 0 }
    let shown = big.prefix(2), rest = s.models.count - shown.count
    guard !shown.isEmpty else { return s.models.map { modelName($0.model) }.joined(separator: ", ") }
    let names = shown.map { shown.count > 1 ? "\(modelName($0.model)) \(percent($0.total / s.cost))" : modelName($0.model) }
    return names.joined(separator: ", ") + (rest > 0 ? " +\(rest)" : "")
}

func percent(_ v: Double) -> String { v > 0 && v < 0.01 ? "<1%" : v.formatted(.percent.precision(.fractionLength(0))) }
