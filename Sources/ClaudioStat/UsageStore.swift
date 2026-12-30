import Foundation

/// Readings further apart than this leave a gap. The slowest refresh is every 10 minutes.
nonisolated let gapLength: TimeInterval = 15 * 60

extension Sample {
    /// Whether Claude's resets prove the Mac's clock wrong. Ahead: all of them are over. Behind: there is a later reading,
    /// and one of them is further off than its limit lasts.
    nonisolated func hasWrongClock(after last: Date?) -> Bool {
        let resets = [(usage.session, 5.0), (usage.week, 168)].compactMap { limit, length in
            limit?.resetsAt.map { (left: $0.timeIntervalSince(at) / 3600, length: length) }
        }
        if !resets.isEmpty, resets.allSatisfy({ $0.left <= -1 }) { return true }
        return last ?? at > at && resets.contains { $0.left > $0.length + 0.25 }
    }
}

/// The same limit window by its reset, as in sameWindow().
nonisolated func isSameReset(_ a: Date?, _ b: Date?) -> Bool {
    guard let a, let b else { return a == b }
    return abs(a.timeIntervalSince(b)) < 3600
}

/// The highest percent read of a limit in its latest window. Only what goes beyond it counts as used, as Claude can
/// answer some points less in between.
nonisolated struct Peak: Codable, Equatable {
    var percent: Int
    var reset: Date?
}

/// The percent points a reading adds. A new window counts from 0, and an answer from one that is over adds nothing.
nonisolated func rise(_ peak: inout Peak?, to limit: Limit?, at now: Date) -> Int {
    guard let limit else { return 0 }
    let fresh = Peak(percent: limit.percent, reset: limit.resetsAt)
    guard let last = peak else {
        peak = fresh
        return 0
    }
    if let before = last.reset, let reset = limit.resetsAt, !isSameReset(before, reset) {
        guard reset > now else { return 0 }
        peak = fresh
        return limit.percent
    }
    peak = Peak(percent: max(last.percent, limit.percent), reset: last.reset ?? limit.resetsAt)
    return max(0, limit.percent - last.percent)
}

/// Whether a reading can be another account's than the one before: a limit resets at another time though its window isn't
/// over, or the week is another one, which happens once a week.
nonisolated func mayBeAnotherAccount(_ new: Usage, after old: Usage?, now: Date) -> Bool {
    guard let old else { return false }
    if !isSameReset(old.week?.resetsAt, new.week?.resetsAt) { return true }
    return old.session?.resetsAt.map { $0 > now && !isSameReset($0, new.session?.resetsAt) } ?? false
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
    var through: Date?  // the last reading counted: not the latest one after the clock ran ahead
    // Here and not taken from the saved readings: those can miss the last ones the file has, which would count twice.
    var session: Peak?
    var week: Peak?
    var hours: [HourUse] = []

    /// Counts what was used since the reading before. True when that left something to save. Hours from later than now stay:
    /// nothing tells for sure whether the clock ran ahead then or runs behind now.
    @discardableResult
    mutating func add(_ new: Sample) -> Bool {
        let reset = new.usage.week?.resetsAt
        guard !new.hasWrongClock(after: through), reset ?? .distantFuture > new.at || isSameReset(reset, week?.reset ?? reset) else { return false }
        let gap = through.flatMap { new.at.timeIntervalSince($0) > gapLength ? $0 : nil }
        through = new.at
        let start = Calendar.current.dateInterval(of: .hour, for: new.at)?.start ?? new.at
        var index = hours.lastIndex { $0.start <= start } ?? -1, isNew = false
        if index >= 0, hours[index].start == start, isSameReset(hours[index].reset ?? reset, reset ?? hours[index].reset) {
            hours[index].reset = hours[index].reset ?? reset
        } else {
            index += 1
            hours.insert(HourUse(start: start, reset: reset), at: index)
            isNew = true
        }
        let ofSession = rise(&session, to: new.usage.session, at: new.at), ofWeek = rise(&week, to: new.usage.week, at: new.at)
        hours[index].session += ofSession
        hours[index].week += ofWeek
        if let gap, ofSession > 0 { hours[index].sessionGap = gap }
        if let gap, ofWeek > 0 { hours[index].weekGap = gap }
        // 12 months before this limit week, which Claude tells: the Mac's clock can run ahead.
        if isNew, let reset {
            let oldest = Calendar.current.date(byAdding: .month, value: -12, to: reset.addingTimeInterval(-168 * 3600)) ?? .distantPast
            hours.removeFirst(hours.firstIndex { $0.start >= oldest } ?? 0)
        }
        return isNew || ofSession > 0 || ofWeek > 0
    }

    /// Counts the readings saved elsewhere that the file doesn't have: all of them after the update that brought the
    /// file, and the last ones after it couldn't be written. After the clock was set back, a later one can be counted
    /// already, so none counts from a window older than the last one counted.
    mutating func catchUp(with samples: [Sample]) -> Bool {
        func isOlder(_ limit: Limit?, _ peak: Peak?) -> Bool {
            guard let reset = limit?.resetsAt, let last = peak?.reset else { return false }
            return reset < last && !isSameReset(reset, last)
        }
        var changed = false
        for sample in samples where sample.at > through ?? .distantPast && !isOlder(sample.usage.session, session) && !isOlder(sample.usage.week, week) {
            if add(sample) { changed = true }
        }
        return changed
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

    func hours(_ profile: String, now: Date) -> [HourUse] { (logs[profile]?.hours ?? []).filter { $0.start <= now } }

    func add(_ new: Sample, to profile: String) {
        if logs[profile, default: UsageLog()].add(new) || problem == .unwritable { save() }
    }

    func catchUp(_ profile: String, with samples: [Sample]) {
        var usage = logs[profile] ?? UsageLog()
        guard usage.catchUp(with: samples) else { return }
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
