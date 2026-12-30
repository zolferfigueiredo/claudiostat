import AppKit
import Charts
import ClaudioStatStrings
import SwiftUI

/// Built when Usage history opens, and let go when it closes, like the Settings window.
var historyWindow: NSWindow?

func makeHistoryWindow() -> NSWindow {
    let page = NSHostingController(rootView: HistoryView())
    page.sizingOptions = .preferredContentSize
    let window = NSWindow(contentViewController: page)
    window.styleMask = [.titled, .closable]
    window.title = tr("history")
    window.isReleasedWhenClosed = false
    window.delegate = delegate
    window.center()
    return window
}

extension AppDelegate {
    @objc func showHistory() {
        NSApp.activate()
        if historyWindow == nil { historyWindow = makeHistoryWindow() }
        historyWindow?.makeKeyAndOrderFront(nil)
    }
}

extension Notification.Name {
    /// After every reading, also a failed one, and every minute for the countdowns.
    static let usageChanged = Notification.Name("usageChanged")
}

extension Color {
    /// The website's orange. A step darker on white, where the lighter one falls under 3:1.
    static let usage = Color(
        nsColor: NSColor(name: nil) { look in
            look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 0xee / 255, green: 0x70 / 255, blue: 0x48 / 255, alpha: 1)
                : NSColor(srgbRed: 0xe0 / 255, green: 0x63 / 255, blue: 0x3c / 255, alpha: 1)
        })
}

/// The estimates and the bars of one profile.
struct HistoryView: View {
    static let width: CGFloat = 640

    var time: Date?  // a fixed one for pictures, else now
    @State var period = Period.hour
    @State var back = 0  // how many times the bars were paged back
    @State private var profile = delegate.profile
    @State private var changes = 0

    var body: some View {
        let _ = changes
        let now = time ?? .now, profiles = delegate.allProfiles, path = profiles.contains(profile) ? profile : delegate.profile
        let account = delegate.accounts[path], usage = account?.usage, samples = account?.samples ?? []
        let hours = delegate.store.hours(path, now: now), history = History(period, hours, back: back, now: now)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("estimates")).font(.headline)
                Spacer()
                if profiles.count > 1 {
                    Picker(
                        tr("profile"),
                        selection: Binding(
                            get: { path },
                            set: {
                                profile = $0; back = 0
                            })
                    ) {
                        ForEach(profiles, id: \.self) { Text(profileName($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            .frame(height: 24)
            HStack(spacing: 12) {
                EstimateCard(key: "session", limit: usage?.session, estimate: sessionEstimate(samples, now: now), now: now)
                EstimateCard(key: "week", limit: usage?.week, estimate: weekEstimate(samples, hours, now: now), now: now)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker(
                    tr("view"),
                    selection: Binding(
                        get: { period },
                        set: {
                            period = $0; back = 0
                        })
                ) {
                    ForEach(Period.allCases, id: \.self) { Text(tr("by_\($0.rawValue)")).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                HStack(spacing: 3) {
                    arrow("chevron.left", tr("previous")) { back += 1 }.disabled(!history.goesBack)
                    Text(back == 0 ? tr("last.\(period.rawValue)") : history.range).font(.subheadline)
                    arrow("chevron.right", tr("next")) { back -= 1 }.disabled(back == 0)
                }
                .padding(.trailing, -7)  // the sign, not its frame, ends where the box below does
            }
            .padding(.top, 8)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("chart.\(period.rawValue)")).font(.subheadline.weight(.semibold))
                    UsageChart(history: history).frame(height: 190)
                    let late = history.bars.contains { $0.readings == .late }
                    if history.missesReadings || late {
                        Text(tr("gap_note") + (late ? " " + tr("late_note") : ""))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(8)
            }
            Tiles(history: history)
            Group {
                if let problem = delegate.store.problem {
                    Label {
                        Text(problem.text)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: .systemOrange))
                    }
                } else {
                    Text(tr("kept")).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: Self.width)
        // The language and the profiles are settings; the readings come on their own.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in changes += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .usageChanged)) { _ in changes += 1 }
    }

    /// As easy to hit as a button, not just the size of its sign.
    private func arrow(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel(title)
    }
}

extension UsageStore.Problem {
    var text: String {
        switch self {
        case .unreadable: tr("history_unreadable")
        case .damaged(let file): tr("history_damaged", ["file": file])
        case .unwritable: tr("history_unwritable")
        }
    }
}

struct EstimateCard: View {
    let key: String  // session or week
    let limit: Limit?
    let estimate: Estimate?
    let now: Date

    var body: some View {
        let outlook = Outlook(limit, estimate, paused: delegate.paused)
        let left = limit?.resetsAt.map { $0.timeIntervalSince(now) }.flatMap { $0 > 0 ? $0 : nil }
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tr(key)).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(percent(limit?.percent)).font(.title3.weight(.semibold))
                }
                UsedBar(used: Double(limit?.percent ?? 0), outlook: outlook).padding(.bottom, 4)
                if case .estimate(let estimate) = outlook {
                    headline(estimate).font(.body.weight(.medium))
                    Text(estimate.runsOut ? tr("reset_in", ["time": span(estimate.left)]) : tr("at_reset", estimate.percents.merging(["time": span(estimate.left)]) { $1 }))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let change = estimate.change {
                        Label(tr(change.key), systemImage: change.symbol).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text(tr("estimate_rate")).font(.caption).foregroundStyle(.secondary)
                } else {
                    switch outlook {
                    case .reached: Text(tr("notify_reached")).font(.body.weight(.medium))
                    case .paused: Text(tr("paused")).font(.body.weight(.medium))
                    case .idle where key == "session": Text(tr("no_session")).font(.body.weight(.medium))
                    default:
                        Text(tr("no_data")).font(.body.weight(.medium))
                        Text(tr("needs_\(key)")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let left { Text(tr("reset_in", ["time": span(left)])).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .lineLimit(2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private func headline(_ estimate: Estimate) -> some View {
        HStack(spacing: 5) {
            if estimate.lasts {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
                Text(tr("lasts"))
            } else {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: estimate.runsOut ? .systemRed : .systemOrange))
                Text(estimate.runsOut ? tr("runs_out", estimate.times) : tr("might"))
            }
        }
    }
}

extension Change {
    var key: String { self == .faster ? "faster" : self == .slower ? "slower" : "steady" }
    var symbol: String { self == .faster ? "arrow.up.right" : self == .slower ? "arrow.down.right" : "arrow.right" }
}

/// What is used, then the estimate: light up to its low end, lighter up to the high one.
struct UsedBar: View {
    let used: Double
    let outlook: Outlook

    var body: some View {
        GeometryReader { geo in
            let width = { (percent: Double) in geo.size.width * min(100, max(0, percent)) / 100 }
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.12))
                if case .estimate(let estimate) = outlook {
                    Rectangle().fill(Color.usage.opacity(0.3)).frame(width: width(estimate.high))
                    Rectangle().fill(Color.usage.opacity(0.35)).frame(width: width(estimate.low))
                }
                Rectangle().fill(Color.usage).frame(width: width(used))
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)  // the card's text says it all
    }
}

struct UsageChart: View {
    let history: History

    private var most: Int { history.bars.map(\.used).max() ?? 0 }
    /// Four steps at most, up to 100%.
    private var step: Int { history.period == .week ? 25 : [5, 10, 20].first { $0 * 4 >= most } ?? 25 }
    /// Room above the highest bar for its number, but a week ends at 100%.
    private var top: Int {
        history.period == .week ? max(100, most) : max(step * 2, Int((Double(most) * 1.12 / Double(step)).rounded(.up)) * step)
    }

    var body: some View {
        let peak = history.peak, average = history.average.flatMap { $0 >= 1 ? $0 : nil }
        Chart {
            ForEach(history.gaps, id: \.lowerBound) { gap in
                RectangleMark(xStart: .value("", Double(gap.lowerBound) - 0.5), xEnd: .value("", Double(gap.upperBound) + 0.5))
                    .foregroundStyle(Color.primary.opacity(0.06))  // Color, as in a chart .primary is its tint
                    .annotation(position: .overlay, alignment: .top) {
                        // Never broken inside a word: in a gap too narrow for one, the note under the chart says it.
                        ViewThatFits(in: .horizontal) {
                            Text(tr("no_readings")).fixedSize()
                            Text(tr("no_readings").replacing(" ", with: "\n")).fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                        .font(.caption2).foregroundStyle(Color.secondary).multilineTextAlignment(.center).padding(.top, 6)
                    }
            }
            ForEach(history.bars) { bar in
                BarMark(
                    x: .value("", Double(bar.id)), y: .value(tr("chart.\(history.period.rawValue)"), bar.used),
                    width: .fixed(history.period == .hour ? 14 : 22)
                )
                .foregroundStyle(Color.usage.opacity(bar.readings == .late ? 0.45 : 1))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .accessibilityLabel(history.name(bar))
                .accessibilityValue(bar.readings == .none ? tr("no_readings") : percent(bar.used))
                .annotation(position: .top, spacing: 3) {
                    if bar.id == peak?.id { Text(percent(bar.used)).font(.caption.weight(.semibold)).foregroundStyle(Color.primary) }
                }
            }
            if let average {
                RuleMark(y: .value("", average))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartXScale(domain: -0.5...Double(history.bars.count) - 0.5)
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(preset: .aligned, values: ticks) { value in
                AxisValueLabel(centered: false, anchor: .top) {
                    Text(history.tick(Int(value.as(Double.self) ?? 0))).font(.caption2).multilineTextAlignment(.center)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: 0, through: top, by: step))) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.primary.opacity(0.1))
                AxisValueLabel { Text(percent(value.as(Int.self))).font(.caption2.monospacedDigit()) }
            }
            if let average {
                AxisMarks(position: .trailing, values: [average]) { _ in
                    AxisValueLabel {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(tr("average"))
                            Text(percent(Int(average.rounded())))
                        }
                        .font(.caption2)
                    }
                }
            }
        }
    }

    private var ticks: [Double] {
        history.bars.filter { history.period != .hour || Calendar.current.component(.hour, from: $0.start) % 3 == 0 }.map { Double($0.id) }
    }
}

extension History {
    /// The app's language, with the day and month in the Mac's order.
    private var days: Date.FormatStyle {
        Date.FormatStyle(locale: Locale(identifier: [Language.current.rawValue, Locale.current.region?.identifier].compactMap { $0 }.joined(separator: "_")))
    }

    private func hour(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    private func day(_ date: Date) -> String { date.formatted(days.day().month(.abbreviated)) }

    /// The axis: "18:00", or the day over its weekday or month.
    func tick(_ index: Int) -> String {
        guard bars.indices.contains(index) else { return "" }
        let start = bars[index].start, day = start.formatted(days.day())
        switch period {
        case .hour: return hour(start)
        case .day: return "\(day)\n\(start.formatted(days.weekday(.abbreviated)))"
        case .week: return "\(day)\n\(start.formatted(days.month(.abbreviated)))"
        }
    }

    /// One bar in words: "10:00 to 11:00", "Wed 4 Nov", "week from 13 Oct".
    func name(_ bar: UsageBar) -> String {
        switch period {
        case .hour: tr("from_to", ["from": hour(bar.start), "to": hour(bar.end)])
        case .day: bar.start.formatted(days.weekday(.abbreviated).day().month(.abbreviated))
        case .week: tr("week_from", ["day": day(bar.start)])
        }
    }

    /// All of them: "11 Nov, 17:00 to 12 Nov, 17:00" or "15 Oct to 28 Oct".
    var range: String {
        let start = bars[0].start, last = bars[bars.count - 1]
        return period == .hour
            ? tr("from_to", ["from": "\(day(start)), \(hour(start))", "to": "\(day(last.end)), \(hour(last.end))"])
            : tr("from_to", ["from": day(start), "to": day(period == .day ? last.start : last.end)])
    }
}

/// Average, peak, trend and the time before, in one row.
struct Tiles: View {
    let history: History

    var body: some View {
        let period = history.period.rawValue
        GroupBox {
            HStack(alignment: .top, spacing: 0) {
                tile("average", history.average.map { percent(Int($0.rounded())) }, tr(history.period == .hour ? "an_hour" : "a_\(period)"))
                tile("peak", history.peak.map { percent($0.used) }, history.peak.map(history.name))
                tile("trend", history.trend.map { tr($0 == .faster ? "rising" : $0 == .slower ? "falling" : "steady") }, tr("trend.\(period)"), symbol: history.trend?.symbol)
                tile("compared", history.compared.map { tr($0 < 0 ? "less" : "more", ["n": abs($0)]) }, tr("than.\(period)"))
            }
            .padding(8)
        }
    }

    private func tile(_ label: String, _ value: String?, _ detail: String?, symbol: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr(label)).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.callout.weight(.semibold)).foregroundStyle(.secondary) }
                Text(value ?? "-")
            }
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            Text(value == nil ? tr("no_data") : detail ?? "").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 14)
        .accessibilityElement(children: .combine)
    }
}
