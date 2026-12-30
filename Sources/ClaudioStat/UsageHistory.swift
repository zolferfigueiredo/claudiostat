import ClaudioStatStrings
import Foundation

nonisolated enum Period: String, CaseIterable {
    case hour, day, week

    var count: Int { self == .hour ? 24 : self == .day ? 14 : 12 }
    /// How many of its latest bars the trend sets against as many before them.
    var recent: Int { self == .hour ? 3 : self == .day ? 7 : 4 }
}

/// What was used in one hour, day or limit week, in percent of the session or the weekly limit.
nonisolated struct UsageBar: Identifiable, Equatable {
    enum Readings { case complete, late, none }

    let id: Int
    let start: Date
    let end: Date
    var used = 0
    /// late: some of it was found after a gap that began before the bar, so it can be from then.
    var readings = Readings.none
}

nonisolated enum Change { case faster, steady, slower }

nonisolated struct History {
    let period: Period
    let bars: [UsageBar]
    /// The bar before those too: without the running day the trend needs it.
    private let all: [UsageBar]
    /// All that was used in as long a time right before, up to the same point. Nil when the readings don't go back that far.
    let before: Int?
    let first: Date?  // the hour of the first reading there is
    private let running: Bool  // the last bar isn't over yet

    /// `back` is how many times the bars were paged back.
    init(_ period: Period, _ hours: [HourUse], back: Int = 0, now: Date) {
        let calendar = Calendar.current, count = period.count, hour: TimeInterval = 3600
        let spans: [DateInterval]  // one more than the bars
        switch period {
        case .hour:
            let end = (calendar.dateInterval(of: .hour, for: now)?.end ?? now).addingTimeInterval(Double(-back * count) * hour)
            spans = (-1..<count).map { DateInterval(start: end.addingTimeInterval(Double($0 - count) * hour), duration: hour) }
        case .day:
            let today = calendar.startOfDay(for: now)
            spans = (-1..<count).compactMap { calendar.date(byAdding: .day, value: $0 + 1 - count * (back + 1), to: today) }
                .compactMap { calendar.dateInterval(of: .day, for: $0) }
        case .week:
            var ends = weekResets(hours, now: now)
            while ends.count <= count * (back + 1) { ends.insert(ends[0].addingTimeInterval(-168 * hour), at: 0) }
            spans = ends.dropLast(count * back).suffix(count + 1).map { DateInterval(start: $0.addingTimeInterval(-168 * hour), end: $0) }
        }
        let start = spans[1].start, end = spans[count].end, limit = period == .hour ? \HourUse.session : \.week
        // The hour a week starts over in begins before that week.
        let shown = hours.filter { $0.start > spans[0].start.addingTimeInterval(-hour) && $0.start < end }
        all = spans.enumerated().map { index, span in
            var bar = UsageBar(id: index - 1, start: span.start, end: span.end)
            for use in shown where period == .week && use.reset != nil ? isSameReset(use.reset, span.end) : use.start >= span.start && use.start < span.end {
                bar.used += use[keyPath: limit]
                let gap = period == .hour ? use.sessionGap : use.weekGap
                if gap ?? .distantFuture < span.start { bar.readings = .late } else if bar.readings == .none { bar.readings = .complete }
            }
            return bar
        }
        bars = Array(all.dropFirst())
        self.period = period
        first = hours.first?.start
        running = end > now
        let length = end.timeIntervalSince(start), from = start.addingTimeInterval(-length), upTo = min(start, now.addingTimeInterval(-length))
        before =
            first ?? .distantFuture > from
            ? nil : hours.filter { $0.start >= from && $0.start < start && $0.start <= upTo }.reduce(0) { $0 + $1[keyPath: limit] }
    }

    /// The bars since the first reading.
    private func known(_ bars: [UsageBar]) -> ArraySlice<UsageBar> { bars.drop { $0.end <= first ?? .distantFuture } }

    /// Once there are three bars with readings.
    var average: Double? {
        let known = known(bars)
        return known.count { $0.readings != .none } < 3 ? nil : Double(known.reduce(0) { $0 + $1.used }) / Double(known.count)
    }

    /// Not a late bar: it can hold more than its own time.
    var peak: UsageBar? { bars.filter { $0.readings == .complete && $0.used > 0 }.max { $0.used < $1.used } }

    /// The latest bars against as many before them, steady within a tenth. The one still running would always look low.
    var trend: Change? {
        let over = running ? known(all).dropLast() : known(all), n = period.recent
        let late = over.suffix(n), early = over.dropLast(n).suffix(n)
        guard early.count == n, [late, early].allSatisfy({ $0.contains { $0.readings != .none } }) else { return nil }
        let now = Double(late.reduce(0) { $0 + $1.used }), before = Double(early.reduce(0) { $0 + $1.used })
        return now > before * 1.1 ? .faster : now < before * 0.9 ? .slower : .steady
    }

    /// In percent of what was used before.
    var compared: Int? {
        guard let before, before > 0 else { return nil }
        return Int((Double(bars.reduce(0) { $0 + $1.used }) / Double(before) * 100).rounded()) - 100
    }

    /// The runs of bars without readings.
    var gaps: [ClosedRange<Int>] {
        bars.filter { $0.readings == .none }.reduce(into: []) { runs, bar in
            if let last = runs.last, last.upperBound == bar.id - 1 { runs[runs.count - 1] = last.lowerBound...bar.id } else { runs.append(bar.id...bar.id) }
        }
    }

    /// Whether a gap is one in the readings, not the time before the first.
    var missesReadings: Bool { known(bars).contains { $0.readings == .none } }
    var goesBack: Bool { first ?? .distantFuture < bars[0].start }
}

/// The resets of the limit weeks up to the running one. Weeks without a reading are filled in.
nonisolated private func weekResets(_ hours: [HourUse], now: Date) -> [Date] {
    let week: TimeInterval = 168 * 3600
    var ends: [Date] = []
    for reset in hours.lazy.compactMap(\.reset) where !isSameReset(ends.last, reset) && !ends.contains(where: { isSameReset($0, reset) }) {
        while let last = ends.last, reset.timeIntervalSince(last) > 1.5 * week { ends.append(last.addingTimeInterval(week)) }
        ends.append(reset)
    }
    if ends.isEmpty { ends = [now.addingTimeInterval(week)] }
    while let last = ends.last, last <= now { ends.append(last.addingTimeInterval(week)) }
    return ends
}

/// Where a limit is heading if it goes on like this. Always a range, as the rate is measured in whole percents.
nonisolated struct Estimate {
    /// Percent at the reset, not capped, at the slower and the faster rate.
    let low: Double
    let high: Double
    /// Seconds until 100% at the faster and the slower rate.
    let early: TimeInterval
    let late: TimeInterval
    let left: TimeInterval  // until the reset
    let change: Change?

    /// `rates` are in percent per hour.
    init(used: Int, left: TimeInterval, rates: ClosedRange<Double>, change: Change?) {
        low = Double(used) + rates.lowerBound * left / 3600
        high = Double(used) + rates.upperBound * left / 3600
        early = Double(100 - used) / rates.upperBound * 3600
        late = Double(100 - used) / rates.lowerBound * 3600
        self.left = left
        self.change = change
    }

    var lasts: Bool { high <= 100 }
    var runsOut: Bool { low > 100 }

    /// When it runs out, outwards to whole 5 minutes: it isn't good to the minute, and stays a range.
    var times: [String: Any] {
        ["early": span((early / 300).rounded(.down) * 300), "late": span((late / 300).rounded(.up) * 300)]
    }
    /// Percent at the reset, outwards too. More than all of it can't be used, and float noise (81.0000001) isn't a percent.
    var percents: [String: Any] { ["low": min(99, Int(low + 1e-6)), "high": min(100, Int((high - 1e-6).rounded(.up)))] }
    /// The menu's: "Estimate: 69% to 81% at the reset".
    var line: String { tr("estimate_short", ["what": runsOut ? tr("runs_out_line", times) : tr("at_reset_line", percents)]) }
}

/// The readings since the last gap.
nonisolated func unbroken(_ samples: [Sample]) -> ArraySlice<Sample> {
    var start = max(0, samples.count - 1)
    while start > 0, samples[start].at.timeIntervalSince(samples[start - 1].at) <= gapLength { start -= 1 }
    return samples[start...]
}

/// What a limit rose by between two times so long before the last reading, or nil when the readings don't go back that far.
nonisolated func risen(_ run: ArraySlice<Sample>, _ limit: KeyPath<Usage, Limit?>, from: TimeInterval, to: TimeInterval = 0) -> Int? {
    guard let first = run.first, let last = run.last, last.at.timeIntervalSince(first.at) >= from else { return nil }
    var peak: Peak?
    return run.reduce(0) { sum, sample in
        let more = rise(&peak, to: sample.usage[keyPath: limit], at: sample.at), ago = last.at.timeIntervalSince(sample.at)
        return ago < from && ago >= to ? sum + more : sum
    }
}

/// The limit an estimate can start from: read just now, open, and with a reset ahead.
nonisolated private func open(_ limit: KeyPath<Usage, Limit?>, _ samples: [Sample], now: Date) -> (used: Int, reset: Date, at: Date)? {
    guard let last = samples.last, now.timeIntervalSince(last.at) < gapLength, let limit = last.usage[keyPath: limit],
        !limit.locked, limit.percent < 100, let reset = limit.resetsAt, reset > now
    else { return nil }
    return (limit.percent, reset, last.at)
}

private nonisolated func change(_ recent: Double, _ earlier: Double) -> Change {
    recent >= earlier * 1.5 && recent - earlier >= 3 ? .faster : recent <= earlier * 0.5 && earlier - recent >= 3 ? .slower : .steady
}

/// The slowest and the fastest rate behind a rise in whole percents, in percent per hour.
nonisolated private func rates(_ points: Int, over hours: Double) -> [Double] {
    [Double(max(0, points - 1)) / hours, Double(points + 1) / hours]
}

/// The session at the rates of the last 30 and the last 60 minutes. Needs 30 minutes of it without a gap and a rise of 3%.
nonisolated func sessionEstimate(_ samples: [Sample], now: Date) -> Estimate? {
    guard let session = open(\.session, samples, now: now) else { return nil }
    let run = unbroken(samples), began = session.reset.addingTimeInterval(-5 * 3600), half: TimeInterval = 1800
    var found: [Double] = [], most = 0
    for window in [half, 2 * half] {
        // From the reading that long ago, else from the first one, and from 0 when the session began since.
        guard let base = run.last(where: { $0.at <= session.at.addingTimeInterval(-window) }) ?? run.first else { continue }
        let here = isSameReset(base.usage.session?.resetsAt, session.reset)
        let hours = session.at.timeIntervalSince(here ? base.at : max(base.at, began)) / 3600
        guard hours >= 0.5 else { continue }
        let risen = max(0, session.used - (here ? base.usage.session?.percent ?? 0 : 0))
        found += rates(risen, over: hours)
        most = max(most, risen)
    }
    guard most >= 3, let slow = found.min(), let fast = found.max() else { return nil }
    let recent = risen(run, \.session, from: half), earlier = risen(run, \.session, from: 2 * half, to: half)
    return Estimate(
        used: session.used, left: session.reset.timeIntervalSince(now), rates: slow...fast,
        change: earlier.flatMap { earlier in recent.map { change(Double($0), Double(earlier)) } })
}

/// The week at the rate of the last 24 hours and of up to 7 days. Needs a full day of readings.
nonisolated func weekEstimate(_ samples: [Sample], _ hours: [HourUse], now: Date) -> Estimate? {
    guard let week = open(\.week, samples, now: now) else { return nil }
    let day: TimeInterval = 86400
    /// Percent used in that time, and the days it really took. Nil when the readings cover less than a day of it.
    func used(_ days: Double) -> (points: Int, days: Double)? {
        let start = Calendar.current.dateInterval(of: .hour, for: now.addingTimeInterval(-days * day))?.start ?? now
        guard let next = hours.first(where: { $0.start >= start })?.start else { return nil }
        let last = hours.last { $0.start < start }?.start
        var from = last == nil ? next : start, counted = from
        if let last, next.timeIntervalSince(last) > day {
            // What was found after so long can be from any of those days: start after it.
            from = next.addingTimeInterval(3600)
            counted = from
        } else if let gap = hours.lazy.filter({ $0.start == next }).compactMap(\.weekGap).min(), gap < from {
            from = gap
        }
        let took = now.timeIntervalSince(from) / day
        return took < 1 ? nil : (hours.reduce(0) { $1.start >= counted ? $0 + $1.week : $0 }, took)
    }
    guard let recent = used(1), let all = used(7) else { return nil }
    let found = rates(recent.points, over: recent.days * 24) + rates(all.points, over: all.days * 24)
    let earlier = (points: all.points - recent.points, days: all.days - recent.days)
    return Estimate(
        used: week.used, left: week.reset.timeIntervalSince(now), rates: (found.min() ?? 0)...(found.max() ?? 0),
        change: earlier.days < 1 ? nil : change(Double(recent.points) / recent.days, Double(earlier.points) / earlier.days))
}

/// What the window says about a limit.
nonisolated enum Outlook {
    case estimate(Estimate), reached, paused, idle, unknown

    init(_ limit: Limit?, _ estimate: Estimate?, paused: Bool) {
        if let limit, limit.locked || limit.percent >= 100 {
            self = .reached
        } else if paused {
            self = .paused
        } else if limit != nil, let estimate {
            self = .estimate(estimate)
        } else {
            self = limit?.percent == 0 && limit?.resetsAt == nil ? .idle : .unknown
        }
    }
}
