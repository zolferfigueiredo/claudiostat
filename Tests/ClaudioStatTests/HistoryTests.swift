import AppKit
import Testing
@testable import ClaudioStat
@testable import ClaudioStatStrings

private let hour: TimeInterval = 3600, day: TimeInterval = 24 * hour
/// Thursday 12 November 2026, 08:00.
private let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!

/// A reading so many minutes after 08:00. The session resets at 12:00 and the week in 3 days unless told otherwise.
private func reading(_ minutes: Double, _ session: Int, _ week: Int = 20, resets: Double = 4, weekResets: Double = 72) -> Sample {
    Sample(
        at: morning.addingTimeInterval(minutes * 60),
        usage: Usage(
            session: Limit(percent: session, resetsAt: morning.addingTimeInterval(resets * hour), severity: "normal"),
            week: Limit(percent: week, resetsAt: morning.addingTimeInterval(weekResets * hour), severity: "normal")))
}

private func log(_ samples: [Sample]) -> UsageLog {
    var log = UsageLog()
    for (old, new) in zip([nil] + samples.map(Optional.some), samples) { log.add(new, after: old) }
    return log
}

/// An empty folder of its own, for the history file and the settings.
private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "claudiostat-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// The app on that folder, as a launch finds it.
@MainActor private func launch(_ folder: URL, profiles: [String] = [""]) -> AppDelegate {
    let app = AppDelegate()
    app.defaults = UserDefaults(suiteName: folder.appending(path: "settings").path)!
    app.defaults.register(defaults: AppDelegate.settings)
    app.defaults.set(profiles, forKey: "profileList")
    app.store = UsageStore(file: folder.appending(path: "usage-history.json"))
    profiles.forEach(app.load)
    return app
}

// MARK: Counting

@Test func risesCountWhatWasUsed() {
    func rose(_ old: Sample, _ new: Sample) -> Int { rise(\.session, from: old.usage, to: new.usage) }
    #expect(rose(reading(0, 10), reading(3, 14)) == 4)
    #expect(rose(reading(0, 90), reading(3, 6, resets: 9)) == 6, "a new session counts from 0")
    #expect(rose(reading(0, 80), reading(3, 2)) == 2, "so does a limit reset early")
    #expect(rose(reading(0, 14), reading(3, 12)) == 0, "a small step back isn't a reset")
    #expect(rise(\.session, from: Usage(week: Limit(percent: 1)), to: reading(3, 40).usage) == 0, "unknown before")
    let idle = Usage(session: Limit(percent: 0))
    #expect(rise(\.session, from: idle, to: reading(3, 5).usage) == 5, "no session was running")
    #expect(rise(\.session, from: reading(0, 46).usage, to: idle) == 0, "the session ended")
}

@Test func hoursAddUp() {
    let hours = log([reading(0, 0), reading(10, 5, 21), reading(20, 9, 21), reading(61, 12, 22), reading(70, 12, 22)]).hours
    #expect(hours.map(\.session) == [9, 3] && hours.map(\.week) == [1, 1])
    #expect(hours.map(\.start) == [morning, morning.addingTimeInterval(hour)])
    // 41 minutes without a reading.
    #expect(hours.map(\.sessionGap) == [nil, morning.addingTimeInterval(20 * 60)])
}

@Test func anHourWithoutReadingsIsNotAnHourWithoutUse() {
    let hours = log([reading(0, 5), reading(5, 5), reading(185, 5)]).hours
    #expect(hours.map(\.start) == [morning, morning.addingTimeInterval(3 * hour)])
    #expect(hours.allSatisfy { $0.sessionGap == nil }, "nothing was used in the gap")
}

@Test func aWeekStartingOverInsideAnHourKeepsBothWeeksApart() {
    let hours = log([reading(0, 5, 96, weekResets: 0.5), reading(10, 6, 98, weekResets: 0.5), reading(40, 9, 1, weekResets: 168.5)]).hours
    #expect(hours.map(\.week) == [2, 1] && hours.map(\.session) == [1, 3])
    #expect(hours[0].start == hours[1].start)
}

@Test func twelveMonthsAreKept() {
    var log = UsageLog()
    for days in stride(from: 0, through: 500, by: 10) { log.add(reading(Double(days) * 1440, 1), after: nil) }
    let last = morning.addingTimeInterval(500 * day), oldest = Calendar.current.date(byAdding: .month, value: -12, to: last)!
    #expect(log.hours.count == 37 && log.hours[0].start >= oldest)
}

// MARK: The file

@MainActor @Test func theHistorySurvivesARestart() throws {
    let file = try temporaryFolder().appending(path: "sub/usage-history.json"), store = UsageStore(file: file)
    store.add(reading(0, 5), after: nil, to: "")
    store.add(reading(3, 9), after: reading(0, 5), to: "")
    store.add(reading(3, 1), after: nil, to: "/work")
    let again = UsageStore(file: file)
    #expect(again.logs == store.logs && again.logs.count == 2 && again.problem == nil)
    #expect(again.logs[""]?.hours.map(\.session) == [4])
}

@MainActor @Test func aDamagedFileIsSetAside() throws {
    let folder = try temporaryFolder(), file = folder.appending(path: "usage-history.json")
    try Data("{\"\": {\"hours\": [{".utf8).write(to: file)
    let store = UsageStore(file: file)
    guard case .damaged(let aside) = store.problem else { Issue.record("\(String(describing: store.problem))"); return }
    store.add(reading(0, 5), after: nil, to: "")
    #expect(try String(contentsOf: folder.appending(path: aside), encoding: .utf8) == "{\"\": {\"hours\": [{")
    #expect(UsageStore(file: file).logs == store.logs)
}

@MainActor @Test func anUnreadableFileIsLeftAlone() throws {
    let file = try temporaryFolder().appending(path: "usage-history.json"), files = FileManager.default
    UsageStore(file: file).add(reading(0, 5), after: nil, to: "")
    let before = try Data(contentsOf: file)
    try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    let store = UsageStore(file: file)
    #expect(store.problem == .unreadable)
    store.add(reading(60, 9), after: nil, to: "")
    #expect(store.logs[""]?.hours.count == 1, "it goes on in memory")
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    #expect(try Data(contentsOf: file) == before)
}

@MainActor @Test func aFullOrLockedFolderIsTriedAgain() throws {
    let folder = try temporaryFolder(), file = folder.appending(path: "usage-history.json"), files = FileManager.default
    let store = UsageStore(file: file)
    try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    store.add(reading(0, 5), after: nil, to: "")
    store.add(reading(3, 9), after: reading(0, 5), to: "")
    #expect(store.problem == .unwritable && store.logs[""]?.hours.map(\.session) == [4])
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    store.add(reading(6, 9), after: reading(3, 9), to: "")
    #expect(store.problem == nil && UsageStore(file: file).logs == store.logs)
}

// MARK: In the app

@MainActor @Test func theUpdateStartsFromTheReadingsAlreadySaved() throws {
    let folder = try temporaryFolder(), saved = try JSONEncoder().encode([reading(0, 5), reading(3, 9), reading(6, 12), reading(63, 20)])
    UserDefaults(suiteName: folder.appending(path: "settings").path)!.set(saved, forKey: "history")
    let app = launch(folder)
    #expect(app.store.logs[""]?.hours.map(\.session) == [7, 8])
    #expect(app.defaults.data(forKey: "history") == saved, "the readings the pace needs stay as they were")
    app.apply(.ok(reading(66, 22).usage), to: "", now: reading(66, 22).at)
    #expect(app.store.logs[""]?.hours.map(\.session) == [7, 10])
    // The next launch finds the same readings and counts none of them twice.
    #expect(launch(folder).store.logs[""]?.hours.map(\.session) == [7, 10])
}

@MainActor @Test func aProfileGoneTakesItsHistoryWithIt() throws {
    let folder = try temporaryFolder(), app = launch(folder, profiles: ["", "/work"])
    for profile in ["", "/work"] {
        for reading in [reading(0, 5), reading(3, 9)] { app.apply(.ok(reading.usage), to: profile, now: reading.at) }
    }
    app.forgetReadings("/work")
    #expect(app.defaults.object(forKey: "history-/work") == nil && app.accounts["/work"]?.samples.isEmpty == true)
    let next = launch(folder, profiles: ["", "/work"])
    #expect(next.store.logs["/work"] == nil && next.store.logs[""]?.hours.map(\.session) == [4])
}

@MainActor @Test func anotherAccountStartsTheHistoryOver() throws {
    let app = launch(try temporaryFolder())
    app.signedIn("", "one@zolfer.com")
    for reading in [reading(0, 5), reading(3, 9)] { app.apply(.ok(reading.usage), to: "", now: reading.at) }
    app.signedIn("", "one@zolfer.com")
    #expect(app.store.logs[""] != nil, "the same account signed in again")
    app.signedIn("", "two@zolfer.com")
    #expect(app.store.logs[""] == nil && app.defaults.object(forKey: "history") == nil)
    app.apply(.ok(reading(6, 30).usage), to: "", now: reading(6, 30).at)
    #expect(app.store.logs[""]?.hours.map(\.session) == [0], "its first reading has nothing before it")
}
