import AppKit
import DeckhandCore
import SwiftUI

/// Agent hours per human hour: today's number, the last 7 days, and today hour by hour.
struct LeverageView: View {
    let days: [DayActivity]
    @Environment(\.colorScheme) private var scheme
    private var blue: Color { agentBlue(scheme) }
    private var orange: Color { scheme == .dark ? Color(hex: 0xe76624) : Color(hex: 0xf47230) }

    var body: some View {
        if let today = days.last {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Agent hours per human hour").foregroundStyle(.secondary)
                        Text(times(today.ratio)).font(.system(size: 34, weight: .semibold, design: .rounded))
                        Text("\(hours(today.agentHours)) agents, \(hours(today.humanHours)) you")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    week
                }
                timeline(today)
            }
            .help("Agent hours: time each agent and subagent spent working, added up. Your hours: stretches where your messages are at most 15 minutes apart.")
        }
    }

    private var week: some View {
        let top = max(days.compactMap(\.ratio).max() ?? 0, 0.001)
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(days) { d in
                    let isToday = d.id == days.last?.id
                    VStack(spacing: 2) {
                        bar(height: (d.ratio ?? 0) / top * 34.0, width: 9, color: isToday ? blue : .secondary.opacity(0.45))
                            .frame(height: 34, alignment: .bottom)
                        Text(d.start.formatted(.dateTime.weekday(.narrow))).font(.system(size: 9))
                            .foregroundStyle(isToday ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                    .help("\(d.start.formatted(.dateTime.weekday(.wide))): \(times(d.ratio)), \(hours(d.agentHours)) agents, \(hours(d.humanHours)) you")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(d.start.formatted(.dateTime.weekday(.wide))) \(times(d.ratio))")
                }
            }
            Text("7 days \(times(overall))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private var overall: Double? {
        let you = days.reduce(0) { $0 + $1.humanHours }
        return you > 0 ? days.reduce(0) { $0 + $1.agentHours } / you : nil
    }

    private func timeline(_ d: DayActivity) -> some View {
        let peak = d.agents.max() ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 12) {
                key(blue, peak >= 1 ? "Agents working, about \(Int(peak.rounded())) at peak" : "Agents working")
                key(orange, "You")
            }
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(d.agents.indices, id: \.self) { i in
                    VStack(spacing: 2) {
                        bar(height: d.agents[i] / max(peak, 1) * 40.0, width: nil, color: blue).frame(height: 40, alignment: .bottom)
                        Rectangle().fill(.quaternary).frame(height: 1)
                        Rectangle().fill(orange).frame(height: d.you[i] > 0 ? max(2, 8 * d.you[i]) : 0)
                            .frame(height: 8, alignment: .top)
                    }
                    .contentShape(Rectangle())
                    .help("\(d.start.addingTimeInterval(Double(i) * Activity.binSeconds).formatted(date: .omitted, time: .shortened)): \(d.agents[i].formatted(.number.precision(.fractionLength(1)))) agents on average, you \(Int((d.you[i] * Activity.binSeconds / 60).rounded())) min")
                }
            }
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    Text(Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: d.start)?.formatted(.dateTime.hour()) ?? "")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today by time of day. About \(Int(peak.rounded())) agents at peak.")
    }

    private func key(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func bar(height: Double, width: CGFloat?, color: Color) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2).fill(color)
            .frame(width: width, height: height > 0 ? max(1.5, height) : 0)
    }
}

/// The last 7 days as seven tiny bars, for the menu bar. Drawn as a template, so macOS colors it.
func menuBarIcon(_ days: [DayActivity]) -> NSImage? {
    guard let top = days.compactMap(\.ratio).max(), top > 0 else { return nil }
    let image = NSImage(size: NSSize(width: CGFloat(days.count) * 3 - 1, height: 14), flipped: false) { _ in
        for (i, d) in days.enumerated() {
            NSColor.black.withAlphaComponent(i == days.count - 1 ? 1 : 0.5).setFill()
            NSRect(x: CGFloat(i) * 3, y: 1, width: 2, height: CGFloat(max(1.0, (d.ratio ?? 0) / top * 12.0))).fill()
        }
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Agent hours per human hour, last 7 days"
    return image
}

func times(_ v: Double?) -> String { v.map { $0.formatted(.number.precision(.fractionLength($0 < 10 ? 1 : 0))) + "×" } ?? "–" }
private func hours(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) + "h" }

func agentBlue(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(hex: 0x338ced) : Color(hex: 0x257de0) }

private extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
