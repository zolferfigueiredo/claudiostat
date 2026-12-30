import ClaudioStatStrings
import Foundation

/// How readily Smart alerts speak up. Off is no case of its own.
nonisolated enum Sensitivity: String, CaseIterable {
    case low, medium, high

    private func pick<Value>(_ low: Value, _ medium: Value, _ high: Value) -> Value { self == .low ? low : self == .medium ? medium : high }

    /// Between two alerts of one profile.
    var cooldown: TimeInterval { pick(60, 45, 30) * 60 }
    /// The last hour against the usual one, and the least percent it takes.
    var highUse: (times: Double, points: Int) { pick((3, 30), (2, 20), (1.5, 15)) }
    /// How long before its reset a limit runs out, and the percent used by then.
    var sessionOut: (before: TimeInterval, used: Int) { pick((3600, 70), (1800, 50), (900, 30)) }
    var weekOut: (before: TimeInterval, used: Int) { pick((86400, 50), (43200, 30), (21600, 20)) }
    /// The last 30 minutes against the 30 before, and the least percent more.
    var faster: (times: Double, more: Int) { pick((3, 15), (2, 10), (1.5, 8)) }
    /// The percent used that makes a reset within 30 minutes, or a day for the week, worth telling.
    var nearReset: Int { pick(80, 60, 40) }
}

nonisolated struct SmartAlert: Equatable {
    var key: String  // what is sent once per limit window
    /// These don't wait for the cooldown: by its end the limit can be gone.
    var runsOut: Bool { key.hasPrefix("out-") }
    var reset: Date  // which window that is
    var notice: Notice
}

/// All that the last reading calls for, the most pressing first. Nothing while a limit is reached, nor on the first
/// reading after a gap, whose rise can be hours old.
nonisolated func smartAlerts(_ samples: [Sample], _ hours: [HourUse], _ level: Sensitivity, now: Date) -> [SmartAlert] {
    let run = unbroken(samples), before = Array(samples.dropLast()), hour: TimeInterval = 3600
    guard run.count > 1, let usage = samples.last?.usage, let earlier = before.last?.at,
        ![usage.session, usage.week].contains(where: { $0?.locked == true || $0?.percent ?? 0 >= 100 })
    else { return [] }
    var found: [SmartAlert] = []
    func add(_ key: String, _ limit: Limit?, _ title: String, _ body: String, _ values: [String: Any]) {
        guard let reset = limit?.resetsAt, reset > now else { return }
        let values = values.merging(["time": span(reset.timeIntervalSince(now))]) { $1 }
        found.append(SmartAlert(key: key, reset: reset, notice: Notice(kind: .smart, id: "smart-\(key)", title: tr(title), body: tr(body, values))))
    }

    // Two readings in a row: one alone can be a single long answer.
    func runsOut(_ now: Estimate?, _ before: Estimate?, _ limit: Limit?, _ least: (before: TimeInterval, used: Int)) -> Bool {
        limit?.percent ?? 0 >= least.used && [now, before].allSatisfy { $0.map { $0.runsOut && $0.left - $0.late >= least.before } ?? false }
    }
    let session = sessionEstimate(samples, now: now), week = weekEstimate(samples, hours, now: now)
    if runsOut(session, sessionEstimate(before, now: earlier), usage.session, level.sessionOut) {
        add("out-session", usage.session, "n_out.session", "n_out_body", session?.times ?? [:])
    }
    if runsOut(week, weekEstimate(before, hours, now: earlier), usage.week, level.weekOut) {
        add("out-week", usage.week, "n_out.week", "n_out_body", week?.times ?? [:])
    }
    if let recent = risen(run, \.session, from: hour / 2), let before = risen(run, \.session, from: hour, to: hour / 2),
        Double(recent) >= level.faster.times * Double(before), recent - before >= level.faster.more
    {
        add("faster", usage.session, "n_faster", "n_faster_body", ["n": recent, "before": before])
    }
    if let used = risen(run, \.session, from: hour), let usual = usualHour(hours), used >= level.highUse.points, Double(used) >= level.highUse.times * Double(usual) {
        add("high", usage.session, "n_high", "n_high_body", ["n": used, "usual": usual])
    }
    for (id, limit, near) in [("session", usage.session, hour / 2), ("week", usage.week, 24 * hour)] {
        guard let limit, let reset = limit.resetsAt, reset.timeIntervalSince(now) <= near, limit.percent >= level.nearReset else { continue }
        add("near-\(id)", limit, "n_near.\(id)", "n_near_body", ["n": 100 - limit.percent])
    }
    return found
}

/// The middle one of the hours with any use, once there are 20. The hour still running isn't one yet.
nonisolated func usualHour(_ hours: [HourUse]) -> Int? {
    let active = hours.dropLast().filter { $0.session > 0 && $0.sessionGap == nil }.map(\.session).sorted()
    return active.count < 20 ? nil : active[active.count / 2]
}

extension AppDelegate {
    /// The alert to send for the last reading, if any: once per limit window and, unless a limit runs out, not soon after
    /// another one, also after a restart. `alerted`: a percent alert goes out for the same reading, which then is enough.
    func smartAlert(_ samples: [Sample], _ profile: String, alerted: Bool, now: Date) -> Notice? {
        guard let level = Sensitivity(rawValue: defaults.string(forKey: NoticeKind.smart.setting) ?? "") else { return nil }
        var sent = defaults.dictionary(forKey: "smartSent") as? [String: [String: Date]] ?? [:], mine = sent[profile] ?? [:]
        var notice: Notice?
        if !alerted {
            // An alert from later than now was sent while the Mac's clock ran ahead.
            let waits = (0..<level.cooldown).contains(now.timeIntervalSince(mine["last"] ?? .distantPast))
            let found = smartAlerts(samples, store.hours(profile, now: now), level, now: now)
            guard let alert = found.first(where: { ($0.runsOut || !waits) && !isSameReset(mine[$0.key], $0.reset) }) else { return nil }
            mine[alert.key] = alert.reset
            notice = alert.notice
        }
        mine["last"] = now
        sent[profile] = mine
        defaults.set(sent, forKey: "smartSent")
        return notice
    }
}
