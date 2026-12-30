import Foundation

/// Readings further apart than this leave a gap. The slowest refresh is every 10 minutes.
nonisolated let gapLength: TimeInterval = 15 * 60

/// The same limit window by its reset, as in sameWindow().
nonisolated func isSameReset(_ a: Date?, _ b: Date?) -> Bool {
    guard let a, let b else { return a == b }
    return abs(a.timeIntervalSince(b)) < 3600
}

/// The percent points a limit rose by from one reading to the next. A new window counts from 0, and so does one that
/// was reset early.
nonisolated func rise(_ limit: KeyPath<Usage, Limit?>, from old: Usage, to new: Usage) -> Int {
    guard let before = old[keyPath: limit], let now = new[keyPath: limit] else { return 0 }
    if before.resetsAt != nil, now.resetsAt != nil, !sameWindow(before, now) { return now.percent }
    // Claude can take a point or two back, which isn't a reset.
    return now.percent < before.percent - 5 ? now.percent : max(0, now.percent - before.percent)
}

/// What was used in one hour, in percent points of the session and the weekly limit.
nonisolated struct HourUse: Codable, Equatable {
    var start: Date
    var session = 0
    var week = 0
    /// The limit week's reset. The hour in which a week starts over is there twice, once for each week.
    var reset: Date?
    /// Since when there was no reading, when some of the use was found after a gap: it can be from any time in it.
    var sessionGap: Date?
    var weekGap: Date?
}

/// One profile's use by the hour. An hour without a reading isn't in it.
nonisolated struct UsageLog: Codable, Equatable {
    var through: Date?  // the last reading counted
    var hours: [HourUse] = []

    /// Counts what was used since the reading before. True when that left something to save.
    @discardableResult
    mutating func add(_ new: Sample, after old: Sample?) -> Bool {
        through = new.at
        let start = Calendar.current.dateInterval(of: .hour, for: new.at)?.start ?? new.at, reset = new.usage.week?.resetsAt
        var isNew = false
        if let last = hours.last, last.start == start, isSameReset(last.reset ?? reset, reset ?? last.reset) {
            hours[hours.count - 1].reset = last.reset ?? reset
        } else {
            hours.append(HourUse(start: start, reset: reset))
            let oldest = Calendar.current.date(byAdding: .month, value: -12, to: new.at) ?? .distantPast
            hours.removeFirst(hours.firstIndex { $0.start >= oldest } ?? 0)
            isNew = true
        }
        guard let old else { return isNew }
        let session = rise(\.session, from: old.usage, to: new.usage), week = rise(\.week, from: old.usage, to: new.usage)
        let gap = new.at.timeIntervalSince(old.at) > gapLength ? old.at : nil, latest = hours.count - 1
        hours[latest].session += session
        hours[latest].week += week
        if let gap, session > 0 { hours[latest].sessionGap = gap }
        if let gap, week > 0 { hours[latest].weekGap = gap }
        return isNew || session > 0 || week > 0
    }
}

/// Every profile's use over the last 12 months, in one file.
final class UsageStore {
    enum Problem: Equatable {
        case unreadable  // so it is never written over either
        case damaged(String)  // set aside under this name
        case unwritable
    }

    private(set) var logs: [String: UsageLog] = [:]  // by profile
    private(set) var problem: Problem?
    private let file: URL

    init(file: URL) {
        self.file = file
        do {
            logs = try JSONDecoder().decode([String: UsageLog].self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
        } catch is DecodingError {
            let aside = file.deletingPathExtension().lastPathComponent + "-damaged-\(Int(Date.now.timeIntervalSince1970)).json"
            do {
                try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appending(path: aside))
                problem = .damaged(aside)
            } catch { problem = .unreadable }
        } catch { problem = .unreadable }
        if let problem { log.error("usage history: \(String(describing: problem), privacy: .public)") }
    }

    func add(_ new: Sample, after old: Sample?, to profile: String) {
        if logs[profile, default: UsageLog()].add(new, after: old) || problem == .unwritable { save() }
    }

    /// Counts the readings saved elsewhere that the file doesn't have: all of them after the update that brought the
    /// file, and the last ones after it couldn't be written.
    func catchUp(_ profile: String, with samples: [Sample]) {
        var usage = logs[profile] ?? UsageLog(), changed = false
        for (old, new) in zip([nil] + samples.map(Optional.some), samples) where new.at > usage.through ?? .distantPast {
            if usage.add(new, after: old) { changed = true }
        }
        guard changed else { return }
        logs[profile] = usage
        save()
    }

    func clear(_ profile: String) {
        if logs.removeValue(forKey: profile) != nil { save() }
    }

    private func save() {
        guard problem != .unreadable else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(logs).write(to: file, options: .atomic)
            if problem == .unwritable { problem = nil }
        } catch {
            log.error("usage history not saved: \(error.localizedDescription)")
            problem = .unwritable
        }
    }
}
