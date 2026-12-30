import AppKit
import Testing
@testable import ClaudioStat
@testable import ClaudioStatStrings

private let hour: TimeInterval = 3600, day: TimeInterval = 24 * hour
/// Thursday 12 November 2026, 08:00.
private let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!

// The strings expected below are English, whatever language this Mac uses.
private let english: Void = UserDefaults.standard.set("en", forKey: "language")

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
    for sample in samples { log.add(sample) }
    return log
}

/// An empty folder of its own, for the history file and the settings.
private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "claudiostat-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

/// The app on that folder, as a launch finds it.
@discardableResult
@MainActor private func launch(_ folder: URL, _ app: AppDelegate = AppDelegate(), profiles: [String] = [""]) -> AppDelegate {
    app.defaults = UserDefaults(suiteName: folder.appending(path: "settings").path)!
    app.defaults.register(defaults: AppDelegate.settings)
    app.defaults.set(profiles, forKey: "profileList")
    app.store = UsageStore(file: folder.appending(path: "usage-history.json"))
    profiles.forEach(app.load)
    return app
}

// MARK: Counting

@Test func risesCountWhatWasUsed() {
    func rose(_ limits: Limit?..., at hours: Double = 0) -> [Int] {
        var peak: Peak?
        return limits.map { rise(&peak, to: $0, at: morning.addingTimeInterval(hours * hour)) }
    }
    func used(_ percent: Int, resets: Double = 4) -> Limit? { reading(0, percent, resets: resets).usage.session }
    #expect(rose(used(10), used(14)) == [0, 4])
    #expect(rose(used(90), used(6, resets: 9)) == [0, 6], "a new session counts from 0")
    #expect(rose(nil, used(40)) == [0, 0], "unknown before")
    #expect(rose(Limit(percent: 0), used(5)) == [0, 5], "no session was running")
    #expect(rose(used(46), Limit(percent: 0), used(7, resets: 9)) == [0, 0, 7], "a session ended, another began")
    #expect(rose(used(40), used(50), used(42), used(50), used(49), used(50), used(51)) == [0, 10, 0, 0, 0, 0, 1], "a fall isn't used twice")
    #expect(rose(used(5, resets: 9), used(90), used(6, resets: 9), at: 5) == [0, 0, 1], "an answer from the session before")
    #expect(rose(used(50, resets: 9), used(6), used(8)) == [0, 6, 2], "a reset that moved earlier")
}

@Test func aWeekResetThatMovedEarlierGoesOn() {
    let hours = log([reading(0, 5, 30), reading(3, 9, 31), reading(6, 11, 2, weekResets: 48), reading(9, 12, 3, weekResets: 48)]).hours
    #expect(hours.map(\.session) == [4, 3] && hours.map(\.week) == [1, 3])
}

@Test func aReadingOfAWeekThatIsOverDoesNotCount() {
    let samples = [reading(0, 5, 3), reading(10, 9, 4)]
    #expect(log(samples + [reading(13, 30, 90, weekResets: -96)]) == log(samples))
}

@Test func aClockFarAheadLeavesTheHistoryAlone() {
    let samples = (0..<48).map { reading(Double($0) * 60, $0, resets: 50) }
    var log = log(samples)
    #expect(log.hours.count == 48)
    #expect(!log.add(reading(400 * 1440, 48, resets: 50)) && log.hours.count == 48)
    log.add(reading(48 * 60, 50, resets: 50))
    #expect(log.hours.count == 49 && log.hours[48].session == 3, "it goes on once the clock is right")
}

@MainActor @Test func aClockThatRanAheadDoesNotStopTheHistory() throws {
    let folder = try temporaryFolder()
    var sent: [Notice] = []
    func read(_ app: AppDelegate, _ samples: Sample...) {
        app.deliver = { notices, _ in sent += notices }
        for sample in samples { app.apply(.ok(sample.usage), to: "", now: sample.at) }
    }
    func ahead(_ minutes: Double, _ session: Int, _ week: Int) -> Sample { reading(3 * 1440 + minutes, session, week, weekResets: 100) }
    read(launch(folder), reading(0, 10, 78, weekResets: 100), reading(3, 14, 79, weekResets: 100), ahead(6, 20, 80), ahead(9, 21, 81))
    #expect(sent.map(\.id) == ["week"])
    // The clock is right again.
    let app = launch(folder), now = reading(12, 0).at
    read(app, reading(12, 24, 83, weekResets: 100))
    #expect(app.store.hours("", now: now).map { [$0.session, $0.week] } == [[4 + 3, 1 + 2]], "it goes on at once")
    #expect(app.store.logs[""]?.hours.map(\.session) == [7, 7], "and what was saved ahead stays")
    #expect(app.accounts[""]?.samples.map(\.at) == [reading(3, 0).at, now])
    #expect(launch(folder).store.logs == app.store.logs)
    #expect(sent.count == 1, "no second notice at 80%")
}

/// 30 days of hourly readings. The last session resets an hour after the last of them and the week in five days.
private let month: [Sample] = (0..<720).map { index in
    let session = index / 5 * 5 + 5, week = index / 168 * 168 + 168
    return reading(Double(index * 60), index % 5 * 10 + 5, index % 168 / 2, resets: Double(session), weekResets: Double(week))
}

@MainActor @Test(arguments: [8, 20 * 24, 365 * 24]) func aClockThatRunsBehindCostsNothingSaved(_ hours: Double) throws {
    let folder = try temporaryFolder(), app = launch(folder)
    var sent: [Notice] = []
    app.deliver = { notices, _ in sent += notices }
    for sample in month { app.apply(.ok(sample.usage), to: "", now: sample.at) }
    let saved = app.store.logs, times = app.accounts[""]?.samples.map(\.at)
    #expect(saved[""]?.hours.count == 720)
    sent = []
    for minute in [3.0, 6] {
        let late = reading(719 * 60 + minute, 47, 81, resets: 720, weekResets: 840)
        app.apply(.ok(late.usage), to: "", now: late.at.addingTimeInterval(-hours * hour))
    }
    #expect(app.store.logs == saved && app.accounts[""]?.samples.map(\.at) == times)
    #expect(sent.map(\.id) == ["week"] && app.usage?.week?.percent == 81, "shown, with one notice at 80%")
    let right = reading(719 * 60 + 9, 48, 82, resets: 720, weekResets: 840)
    app.apply(.ok(right.usage), to: "", now: right.at)
    let now = try #require(app.store.logs[""]?.hours)
    #expect(now.count == 720 && now.dropLast() == saved[""]?.hours.dropLast())
    #expect(now.last?.session == 13 && now.last?.week == 82 - 23, "what was used meanwhile is found once it is right")
}

/// The same numbers on every run.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = (state ^ (state >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }
    mutating func hits(_ chance: Double) -> Bool { Double.random(in: 0..<1, using: &self) < chance }
}

/// What a limit really had used: every window's percent, by the order of the windows.
private struct Truth {
    var windows = [0.0]
    var reset: Date?
    var percent: Int { Int(windows.last!) }
    var total: Int { windows.reduce(0) { $0 + Int($1) } }
    mutating func use(_ points: Double) { windows[windows.count - 1] = min(100, windows.last! + points) }
    mutating func startOver(_ next: Date?) {
        windows.append(0)
        reset = next
    }
}

/// 300 days in runs of 36 hours, with the app's own counting on what it keeps in memory: use, resets, sleep, a clock set
/// forward and back, and relaunches, some of them after a crash that lost the last reading. Nothing saved may go or
/// shrink, and the total stays between what was read with the clock right and what was really used.
@MainActor @Test func threeHundredDaysNeverLoseOrInventUse() throws {
    for run in 0..<200 {
        var dice = Dice(state: UInt64(run)), time = morning, off: TimeInterval = 0, working = true
        var session = Truth(), week = Truth(reset: morning + .random(in: 1...168, using: &dice) * hour)
        var log = UsageLog(), account = Account()
        var file = log, readings = account.samples  // as last saved
        var hours: [HourUse] = [], read = [[Int: Int](), [Int: Int]()], first = [0, 0]

        func pass(_ minutes: Int) {
            for _ in 0..<minutes {
                time += 60
                if let reset = session.reset, reset <= time { session.startOver(nil) }
                if week.reset! <= time { week.startOver(week.reset! + 168 * hour) }
                if dice.hits(0.01) { working.toggle() }
                guard working else { continue }
                if session.reset == nil { session.reset = time + 5 * hour }
                let points = Double.random(in: 0...1, using: &dice)
                session.use(points)
                week.use(points / 6)
            }
        }
        /// What went wrong, if anything did.
        func fault() -> String? {
            var rest = log.hours[...]
            for old in hours {
                rest = rest.drop { $0.start != old.start || !isSameReset($0.reset, old.reset) }
                guard let now = rest.first, now.session >= old.session, now.week >= old.week else { return "\(old) is gone or less" }
            }
            hours = log.hours
            let counted = [hours.reduce(0) { $0 + $1.session }, hours.reduce(0) { $0 + $1.week }], used = [session.total, week.total]
            for limit in 0...1 {
                let least = read[limit].values.reduce(0, +) - first[limit], most = used[limit] - first[limit]
                if counted[limit] < least || counted[limit] > most { return "\(["session", "week"][limit]) \(counted[limit]), not \(least) to \(most)" }
            }
            return nil
        }

        while time < morning + 36 * hour {
            let windows = session.windows.count + week.windows.count
            pass(dice.hits(0.03) ? .random(in: 20...600, using: &dice) : .random(in: 3...14, using: &dice))
            // Mostly where a window has just started over: that is where a wrong time does harm.
            if !hours.isEmpty, dice.hits(session.windows.count + week.windows.count > windows ? 0.5 : 0.1) {
                let near = Double.random(in: 1...14, using: &dice) * 60, far = Double.random(in: 0.3...200, using: &dice) * hour
                off = off != 0 && dice.hits(0.6) ? 0 : (dice.hits(0.5) ? 1 : -1) * (dice.hits(0.6) ? near : far)
            }
            let sample = Sample(
                at: time + off,
                usage: Usage(session: Limit(percent: session.percent, resetsAt: session.reset), week: Limit(percent: week.percent, resetsAt: week.reset)))
            if hours.isEmpty { first = [session.percent, week.percent] }
            if off == 0 {
                for (limit, truth) in [session, week].enumerated() { read[limit][truth.windows.count] = max(read[limit][truth.windows.count] ?? 0, truth.percent) }
            }
            if log.add(sample) { file = log }
            _ = account.add(sample)
            // A crash can come between the two.
            let crashed = dice.hits(0.02)
            if !crashed { readings = account.samples }
            var found = fault()
            if found == nil, crashed || dice.hits(0.3) {
                log = try JSONDecoder().decode(UsageLog.self, from: JSONEncoder().encode(file))
                account = Account(samples: try JSONDecoder().decode([Sample].self, from: JSONEncoder().encode(readings)))
                if log.catchUp(with: account.samples) { file = log }
                found = fault().map { "after a relaunch, " + $0 }
            }
            if let found { Issue.record("run \(run), \(time): \(found)"); break }
        }
    }
}

@Test func aClockThatMayBeWrongDeletesNothingEither() {
    var log = log(month)
    let saved = log.hours
    // No session runs, so nothing tells whether it is behind now or was ahead before.
    log.add(Sample(at: month[711].at, usage: Usage(week: reading(0, 0, 25, weekResets: 840).usage.week)))
    #expect(log.hours.count == 720 && zip(log.hours, saved).allSatisfy { $0.session >= $1.session && $0.week >= $1.week })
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
    for days in stride(from: 0.0, through: 500, by: 10) { log.add(reading(days * 1440, 1, resets: days * 24 + 4, weekResets: days * 24 + 72)) }
    let week = morning.addingTimeInterval(496 * day), oldest = Calendar.current.date(byAdding: .month, value: -12, to: week)!
    #expect(log.hours.count == 38 && log.hours[0].start >= oldest, "before the running limit week")
    // The clock runs three days ahead for one reading.
    let full = (0...400).map { reading(Double($0) * 1440, 1, resets: Double($0) * 24 + 4, weekResets: Double($0 / 7 + 1) * 168) }
    log = ClaudioStatTests.log(full)
    let saved = log.hours
    log.add(reading(403 * 1440, 1, resets: 400 * 24 + 4, weekResets: 406 * 24))
    #expect(log.hours.dropLast() == saved[...], "none is deleted before its time")
}

// MARK: The file

@MainActor @Test func theHistorySurvivesARestart() throws {
    let file = try temporaryFolder().appending(path: "sub/usage-history.json"), store = UsageStore(file: file)
    store.add(reading(0, 5), to: "")
    store.add(reading(3, 9), to: "")
    store.add(reading(3, 1), to: "/work")
    let again = UsageStore(file: file)
    #expect(again.logs == store.logs && again.logs.count == 2 && again.problem == nil)
    #expect(again.logs[""]?.hours.map(\.session) == [4])
}

@MainActor @Test func aDamagedFileIsSetAside() throws {
    let folder = try temporaryFolder(), file = folder.appending(path: "usage-history.json")
    try Data("{\"\": {\"hours\": [{".utf8).write(to: file)
    let store = UsageStore(file: file)
    guard case .damaged(let aside) = store.problem else { Issue.record("\(String(describing: store.problem))"); return }
    store.add(reading(0, 5), to: "")
    #expect(try String(contentsOf: folder.appending(path: aside), encoding: .utf8) == "{\"\": {\"hours\": [{")
    #expect(UsageStore(file: file).logs == store.logs)
}

@MainActor @Test func anUnreadableFileIsLeftAlone() throws {
    let file = try temporaryFolder().appending(path: "usage-history.json"), files = FileManager.default
    UsageStore(file: file).add(reading(0, 5), to: "")
    let before = try Data(contentsOf: file)
    try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    let store = UsageStore(file: file)
    #expect(store.problem == .unreadable)
    store.add(reading(60, 9), to: "")
    #expect(store.logs[""]?.hours.count == 1, "it goes on in memory")
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    #expect(try Data(contentsOf: file) == before)
}

@MainActor @Test func aFullOrLockedFolderIsTriedAgain() throws {
    let folder = try temporaryFolder(), file = folder.appending(path: "usage-history.json"), files = FileManager.default
    let store = UsageStore(file: file)
    try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    store.add(reading(0, 5), to: "")
    store.add(reading(3, 9), to: "")
    #expect(store.problem == .unwritable && store.logs[""]?.hours.map(\.session) == [4])
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    store.add(reading(6, 9), to: "")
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

@MainActor @Test func aRiseSavedWithoutItsReadingCountsOnce() throws {
    let folder = try temporaryFolder(), app = launch(folder)
    for reading in [reading(0, 5), reading(3, 9)] { app.apply(.ok(reading.usage), to: "", now: reading.at) }
    let saved = app.defaults.data(forKey: "history")
    app.apply(.ok(reading(6, 15).usage), to: "", now: reading(6, 15).at)
    app.defaults.set(saved, forKey: "history")
    let next = launch(folder)
    next.apply(.ok(reading(9, 16).usage), to: "", now: reading(9, 16).at)
    #expect(next.store.logs[""]?.hours.map(\.session) == [11])
}

// MARK: The account

/// An app whose profile has readings of one account, and what it sends and asks from then on.
@MainActor private final class TwoAccounts {
    let app: AppDelegate
    var email: String? = "one@zolfer.com"
    var asked = 0
    var sent: [Notice] = []

    init() async throws {
        app = launch(try temporaryFolder())
        app.askEmail = { [weak self] _ in
            self?.asked += 1
            return self?.email
        }
        app.deliver = { [weak self] notices, _ in self?.sent += notices }
        app.signedIn("", "one@zolfer.com")
        for sample in [reading(0, 90, 30), reading(3, 94, 40)] { await read(sample) }
    }

    func read(_ sample: Sample) async { await app.take(.ok(sample.usage), to: "", now: sample.at) }
    var hours: [[Int]]? { app.store.logs[""]?.hours.map { [$0.session, $0.week] } }
}

@MainActor @Test func aLoginInTheTerminalNeverMixesTwoAccounts() async throws {
    let two = try await TwoAccounts()
    #expect(two.hours == [[4, 10]] && two.asked == 0, "the expected resets need no question")
    two.email = "two@zolfer.com"
    await two.read(reading(6, 60, 85, resets: 3, weekResets: 40))
    #expect(two.asked == 1 && two.hours == [[0, 0]], "the old history is gone")
    await two.read(reading(9, 62, 86, resets: 3, weekResets: 40))
    #expect(two.asked == 1 && two.hours == [[2, 1]])
    two.email = "one@zolfer.com"
    for sample in [reading(12, 94, 40), reading(15, 95, 40)] { await two.read(sample) }
    #expect(two.asked == 2 && two.hours == [[1, 0]] && two.sent.isEmpty)
}

@MainActor @Test func withoutAnAnswerItIsTheSameAccount() async throws {
    let two = try await TwoAccounts()
    func read(_ minutes: Double, _ session: Int, _ week: Int) async { await two.read(reading(minutes, session, week, resets: 5.2, weekResets: 168.2)) }
    two.email = nil
    await read(6, 2, 1)
    await read(9, 5, 79)
    await read(12, 6, 81)
    #expect(two.hours == [[4, 10], [6, 81]] && two.sent.map(\.id) == ["week"], "the history and the notice at 80% go on")
    #expect(two.asked == 3, "asked again at every reading")
    two.email = "one@zolfer.com"
    await read(15, 7, 81)
    await read(18, 8, 81)
    #expect(two.asked == 4 && two.hours == [[4, 10], [8, 81]])
    two.email = nil
    await two.read(reading(21, 40, 50, resets: 3, weekResets: 40))
    two.email = "two@zolfer.com"
    await two.read(reading(24, 41, 50, resets: 3, weekResets: 40))
    #expect(two.asked == 6 && two.hours == [[0, 0]], "another account after all")
}

@MainActor @Test func aProfileWithoutAnEmailAsksOncePerWeek() async throws {
    let app = launch(try temporaryFolder())
    var asked = 0
    app.askEmail = { _ in
        asked += 1
        return nil
    }
    for sample in [reading(0, 5), reading(3, 6)] { await app.take(.ok(sample.usage), to: "", now: sample.at) }
    for minute in [6.0, 9, 12] { await app.take(.ok(reading(minute, 7, 1, weekResets: 168.1).usage), to: "", now: reading(minute, 0).at) }
    #expect(asked == 1)
}

@MainActor @Test func theFirstReadingAfterTheSetupAsksForTheAccount() async throws {
    let two = try await TwoAccounts()
    two.email = "two@zolfer.com"
    two.app.accounts[""]?.asksAccount = true
    await two.read(reading(6, 96, 85))
    #expect(two.asked == 1 && two.hours == [[0, 0]] && two.sent.isEmpty)
}

@MainActor @Test(arguments: ["exec /bin/sleep 30", "trap '' TERM; exec /bin/sleep 30"]) func anAccountCheckThatNeverAnswersIsEnded(_ command: String) async {
    let silent = shell(command), start = ContinuousClock.now
    #expect(await accountEmail(from: silent, within: .milliseconds(200)) == nil)
    #expect(start.duration(to: .now) < .seconds(20))
    silent.waitUntilExit()
    #expect(silent.terminationReason == .uncaughtSignal)
}

@MainActor @Test func theAccountCheckReadsTheEmail() async {
    #expect(await accountEmail(from: shell(#"echo '  "email": "one@zolfer.com",'"#)) == "one@zolfer.com")
}

private func shell(_ command: String) -> Process {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", command]
    return process
}

@Test func whenAReadingCanBeAnotherAccounts() {
    func asks(_ old: Sample, _ new: Sample) -> Bool { mayBeAnotherAccount(new.usage, after: old.usage, now: new.at) }
    #expect(!asks(reading(0, 5), reading(3, 9)) && !asks(reading(0, 90), reading(300, 3, resets: 9)), "a session that began after the last")
    #expect(asks(reading(0, 90), reading(3, 3, resets: 5)) && asks(reading(0, 90), reading(3, 91, weekResets: 90)))
    #expect(!mayBeAnotherAccount(reading(0, 5).usage, after: nil, now: morning))
}

// MARK: Bars

/// So many hours before 16:20 that day.
private let afternoon = morning.addingTimeInterval(8 * hour + 20 * 60)
private func use(_ hoursAgo: Double, session: Int = 0, week: Int = 0, reset: Double = 72, gap: Double? = nil) -> HourUse {
    let start = morning.addingTimeInterval((8 - hoursAgo) * hour), since = gap.map { morning.addingTimeInterval((8 - $0) * hour) }
    return HourUse(start: start, session: session, week: week, reset: morning.addingTimeInterval(reset * hour), sessionGap: since, weekGap: since)
}

@Test func hourBars() {
    let hours = [use(60), use(30, session: 90), use(24, session: 10), use(10, session: 5), use(3, session: 8, gap: 9), use(2, session: 12), use(0, session: 4)]
    let history = History(.hour, hours, now: afternoon)
    #expect(history.bars.count == 24 && history.bars[23].start == morning.addingTimeInterval(8 * hour))
    #expect(history.bars.map(\.used).filter { $0 > 0 } == [5, 8, 12, 4])
    #expect([13, 14, 20, 21, 22, 23].map { history.bars[$0].readings } == [.complete, .none, .late, .complete, .none, .complete])
    #expect(history.gaps == [0...12, 14...19, 22...22] && history.missesReadings)
    #expect(history.peak?.used == 12, "not the late bar, whatever it holds")
    #expect(history.average == 29.0 / 24)
    // 24 hours earlier up to 16:20, so the hour from 16:00 counts there too.
    #expect(history.before == 100 && history.compared == -71)
    let back = History(.hour, hours, back: 1, now: afternoon)
    #expect(back.bars[23].used == 10 && back.bars[17].used == 90 && back.before == nil && back.goesBack)
    #expect(!History(.hour, hours, back: 2, now: afternoon).goesBack)
}

@Test func theFirstDayHasNoAverageYet() {
    let history = History(.hour, [use(1, session: 6), use(0, session: 3)], now: afternoon)
    #expect(history.average == nil && history.trend == nil && history.compared == nil)
    #expect(!history.missesReadings && !history.goesBack && history.peak?.used == 6)
    let empty = Period.allCases.map { History($0, [], now: afternoon) }
    #expect(empty.map(\.bars.count) == [24, 14, 12] && empty.allSatisfy { $0.peak == nil && $0.average == nil && !$0.goesBack })
}

@Test func theTrendLeavesOutTheRunningHour() {
    func trend(_ used: [Int]) -> Change? {
        History(.hour, used.enumerated().map { use(Double(used.count - 1 - $0), session: $1) }, now: afternoon).trend
    }
    #expect(trend([5, 5, 5, 6, 6, 6, 0]) == .faster)
    #expect(trend([5, 5, 5, 5, 5, 6, 0]) == .steady)
    #expect(trend([5, 5, 5, 2, 5, 5, 40]) == .slower)
    #expect(trend([5, 5, 6, 6, 6, 0]) == nil)
    // Asleep for the three hours before: nothing to set the last three against.
    #expect(History(.hour, [use(12), use(3, session: 5), use(2, session: 5), use(1, session: 5)], now: afternoon).trend == nil)
}

@Test func theTrendReachesFarEnoughInEveryView() {
    /// 1% every hour for 100 days, and 2% in the last hours.
    func trend(_ period: Period, doubled last: Double) -> Change? {
        let hours = (0..<2400).reversed().map { ago in
            use(Double(ago), session: Double(ago) <= last ? 2 : 1, week: Double(ago) <= last ? 2 : 1, reset: 72 - 168 * (((64 + Double(ago)) / 168).rounded(.up) - 1))
        }
        return History(period, hours, now: afternoon).trend
    }
    #expect(trend(.hour, doubled: 3) == .faster && trend(.day, doubled: 7 * 24 + 8) == .faster && trend(.week, doubled: 4 * 168 + 103) == .faster)
    #expect(Period.allCases.map { trend($0, doubled: -1) } == [.steady, .steady, .steady])
}

@Test func dayBars() {
    let hours = [use(24 * 28), use(24 * 14, week: 6), use(24 * 14 - 2, week: 3), use(24 * 3, week: 9), use(26, week: 4), use(20, week: 1), use(0, week: 2)]
    let history = History(.day, hours, now: afternoon)
    #expect(history.bars.count == 14 && history.bars[13].start == Calendar.current.startOfDay(for: morning))
    #expect(history.bars.map(\.used).suffix(4) == [9, 0, 5, 2])
    #expect(history.before == 6, "two hours later in the day is past the same point")
}

@Test func aWeekResetThatMovedThereAndBackIsOneBar() {
    let hours = [use(3, week: 5, reset: 72), use(2, week: 1, reset: 48), use(1, week: 2, reset: 72)]
    #expect(History(.week, hours, now: afternoon).bars.suffix(2).map(\.used) == [7, 1])
}

@Test func weekBarsRunFromResetToReset() {
    // Resets every 7 days, without a reading for two of the weeks.
    let hours = [
        use(24 * 38, week: 30, reset: 72 - 24 * 35), use(24 * 32, week: 7, reset: 72 - 24 * 28), use(24 * 11, week: 60, reset: 72 - 24 * 7),
        use(24 * 4, week: 5, reset: 72 - 24 * 7), use(24 * 4, week: 1, reset: 72), use(0, week: 9, reset: 72),
    ]
    let history = History(.week, hours, now: afternoon)
    #expect(history.bars.map(\.used).suffix(6) == [30, 7, 0, 0, 65, 10])
    #expect(history.gaps.last == 8...9 && history.bars[11].end == morning.addingTimeInterval(72 * hour))
    // Nothing was read since that week ended: the running one is still there, empty.
    let later = History(.week, hours, now: afternoon.addingTimeInterval(5 * day))
    #expect(later.bars.map(\.used).suffix(3) == [65, 10, 0] && later.bars[11].readings == .none)
}

// MARK: Estimates

/// A reading every 3 minutes over the last hours, rising by so many percent an hour.
private func readings(from start: Int, perHour: Double, hours: Double = 1, resets: Double = 4) -> [Sample] {
    stride(from: 0, through: hours * 60, by: 3).map { reading($0, start + Int(perHour * $0 / 60), resets: resets) }
}

@Test func sessionEstimates() throws {
    _ = english
    // 40% after an hour at 10% an hour, 3 hours left.
    let steady = try #require(sessionEstimate(readings(from: 30, perHour: 10), now: morning.addingTimeInterval(hour)))
    #expect(steady.low == 40 + 8 * 3 && steady.high == 40 + 12 * 3 && steady.lasts && steady.change == .steady)
    // 70% at 10% an hour: the faster rate just passes 100%.
    let close = try #require(sessionEstimate(readings(from: 60, perHour: 10), now: morning.addingTimeInterval(hour)))
    #expect(!close.lasts && !close.runsOut)
    let out = try #require(sessionEstimate(readings(from: 40, perHour: 40), now: morning.addingTimeInterval(hour)))
    // 20% left at 38% to 42% an hour: 28 to 32 minutes.
    #expect(out.runsOut && out.times as? [String: String] == ["early": "25m", "late": "35m"])
    #expect(close.percents as? [String: Int] == ["low": 94, "high": 100])
    let slow = Estimate(used: 24, left: 10 * hour, rates: 0.01...0.03, change: nil)
    #expect(slow.percents as? [String: Int] == ["low": 24, "high": 25], "still a range")
}

@Test func theSessionEstimateNeedsEnoughToGoBy() {
    let hourLater = morning.addingTimeInterval(hour)
    #expect(sessionEstimate([], now: hourLater) == nil)
    #expect(sessionEstimate(readings(from: 30, perHour: 40, hours: 0.45), now: morning.addingTimeInterval(0.45 * hour)) == nil, "27 minutes")
    #expect(sessionEstimate(readings(from: 30, perHour: 2.9), now: hourLater) == nil, "2%")
    #expect(sessionEstimate(readings(from: 30, perHour: 10), now: hourLater.addingTimeInterval(16 * 60)) == nil, "an old reading")
    let gap = readings(from: 30, perHour: 20).filter { $0.at <= morning.addingTimeInterval(900) || $0.at >= morning.addingTimeInterval(2400) }
    #expect(sessionEstimate(gap, now: hourLater) == nil, "20 minutes since a gap")
    // Began 20 minutes ago: too soon to stretch over 5 hours.
    let young = readings(from: 80, perHour: 5, hours: 0.6, resets: 0.6) + [reading(40, 3, resets: 5.6), reading(56, 12, resets: 5.6)].map { $0 }
    #expect(sessionEstimate(young, now: morning.addingTimeInterval(56 * 60)) == nil)
    var locked = readings(from: 30, perHour: 40)
    locked[locked.count - 1].usage.session?.locked = true
    #expect(sessionEstimate(locked, now: hourLater) == nil)
}

@Test func aSessionThatBeganSinceCountsFromZero() throws {
    let samples = readings(from: 80, perHour: 5, hours: 0.2, resets: 0.25) + stride(from: 15.0, through: 60, by: 3).map { reading($0, Int(($0 - 15) / 3), resets: 5.25) }
    let estimate = try #require(sessionEstimate(samples, now: morning.addingTimeInterval(hour)))
    // 15% in the 45 minutes since 08:15, and 10% in the last 30.
    #expect(estimate.low == 15 + 18 * 4.25 && estimate.high == 15 + 22 * 4.25)
}

@Test func speedingUpAndSlowingDown() {
    func change(_ first: Double, _ second: Double) -> Change? {
        let samples = stride(from: 0.0, through: 60, by: 3).map { reading($0, 10 + Int($0 <= 30 ? first * $0 / 30 : first + second * ($0 - 30) / 30)) }
        return sessionEstimate(samples, now: morning.addingTimeInterval(hour))?.change
    }
    #expect(change(4, 10) == .faster && change(10, 4) == .slower && change(10, 12) == .steady)
    #expect(change(2, 4) == .steady, "2% more is too little to tell")
    #expect(sessionEstimate(readings(from: 10, perHour: 20, hours: 0.75), now: morning.addingTimeInterval(0.75 * hour))?.change == nil)
}

@Test func weekEstimates() throws {
    let samples = [reading(8 * 60 + 18, 10, 30)]
    // 3% a day for 3 days, then 9% in the last 24 hours, 64 hours before the reset.
    let hours = [4, 3, 2, 1].map { use(Double(24 * $0) - 1, week: $0 == 1 ? 9 : 3) }
    let estimate = try #require(weekEstimate(samples, hours, now: afternoon))
    #expect(estimate.lasts && estimate.change == .faster && estimate.low < 45 && estimate.high > 53)
    #expect(weekEstimate(samples, [use(23, week: 9)], now: afternoon) == nil, "less than a day")
    #expect(weekEstimate(samples, [use(25, week: 1), use(3, week: 9)], now: afternoon)?.change == nil, "no earlier day")
    #expect(weekEstimate([reading(8 * 60, 10, 30)], hours, now: afternoon) == nil, "an old reading")
}

@Test func theWeekEstimateNeedsReadingsInItsTime() throws {
    let samples = [reading(8 * 60 + 18, 10, 30)]
    #expect(weekEstimate(samples, [use(21 * 24, week: 5), use(0, week: 30, gap: 21 * 24)], now: afternoon) == nil, "closed for three weeks")
    #expect(weekEstimate(samples, [use(21 * 24, week: 5), use(0)], now: afternoon) == nil, "also when nothing was used")
    let away = [use(100, week: 5), use(99, week: 5), use(20, week: 12, gap: 99), use(10, week: 2)]
    #expect(weekEstimate(samples, away, now: afternoon) == nil, "closed for three days, back for less than one")
    // 30 hours after a week away: 2% to 4% in those, and nothing of the 12% found first.
    let back = [use(200, week: 5), use(30, week: 12, gap: 200)] + (0..<30).map { use(Double($0), week: $0 % 10 == 0 ? 1 : 0) }
    let estimate = try #require(weekEstimate(samples, back.sorted { $0.start < $1.start }, now: afternoon))
    #expect(estimate.high < 30 + 63.7 * 4.5 / 24 && estimate.low >= 30 + 63.6 * 2 / 30)
    // Closed overnight: 6% found at 9 in the morning is from the 15 hours before too.
    let night = [use(47, week: 1), use(38, week: 1), use(23, week: 6, gap: 38), use(1, week: 1)]
    let overnight = try #require(weekEstimate(samples, night, now: afternoon))
    #expect(overnight.high < 30 + 63.7 * 8.1 / 38, "7% in 38 hours, not in 24")
}

@Test func whatTheWindowSaysWithoutAnEstimate() {
    func says(_ limit: Limit?, _ estimate: Estimate? = nil, paused: Bool = false) -> String {
        "\(Outlook(limit, estimate, paused: paused))".prefix { $0 != "(" }.description
    }
    let estimate = Estimate(used: 40, left: hour, rates: 5...6, change: nil)
    #expect(says(Limit(percent: 40, resetsAt: morning), estimate) == "estimate")
    #expect(says(Limit(percent: 40, resetsAt: morning), estimate, paused: true) == "paused")
    #expect(says(Limit(percent: 100, resetsAt: morning, locked: true), paused: true) == "reached")
    #expect(says(Limit(percent: 0)) == "idle" && says(Limit(percent: 4, resetsAt: morning)) == "unknown" && says(nil) == "unknown")
}

// MARK: The window and the tab

/// Lets SwiftUI draw, and AppKit let go.
@MainActor private func settle() async throws { try await Task.sleep(for: .milliseconds(200)) }

@MainActor private func picture(_ view: NSView) throws -> Data {
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    return try #require(bitmap.tiffRepresentation)
}

private struct Weak { weak var object: NSViewController? }

@MainActor @Suite(.serialized) struct HistoryWindows {
    init() throws {
        _ = english
        _ = NSApplication.shared
        launch(try temporaryFolder(), delegate)
        delegate.claudeInstalled = false  // so it isn't paused
    }

    @Test func theTabsKeepTheirPlaces() throws {
        let window = makeSettingsWindow(), tabs = try #require(window.contentViewController as? NSTabViewController)
        #expect(tabs.tabViewItems.map { $0.identifier as? String } == ["general", "menu_bar", "history_tab", "about_tab"])
        #expect(tabs.tabViewItems.map(\.label) == ["General", "Menu Bar", "History", "About"])
        #expect(tabs.selectedTabViewItemIndex == 0, "Settings opens on General")
        // Settings and About in the menu ask for theirs by name.
        for (tab, title, width) in [("about_tab", "About", 480.0), ("history_tab", "History", 640), ("menu_bar", "Menu Bar", 480), ("general", "General", 480)] {
            delegate.select(tab, in: window)
            let item = tabs.tabViewItems[tabs.selectedTabViewItemIndex]
            #expect(item.identifier as? String == tab && item.label == title)
            #expect(item.viewController?.view.fittingSize.width == CGFloat(width))
        }
    }

    @Test func bothShowTheSameReadingsAndLetGoOnceClosed() async throws {
        historyWindow = makeHistoryWindow()
        settingsWindow = makeSettingsWindow()
        delegate.select("history_tab", in: try #require(settingsWindow))
        let pages = [historyWindow?.contentViewController, (settingsWindow?.contentViewController as? NSTabViewController)?.tabViewItems[2].viewController]
            .map { Weak(object: $0) }
        var drawn: [Data] = []
        for percent in [41, 57] {
            let now = Date.now
            delegate.apply(.ok(Usage(session: Limit(percent: percent, resetsAt: now.addingTimeInterval(2 * hour)))), to: "", now: now)
            try await settle()
            let pictures = try pages.map { try picture(try #require($0.object).view) }
            #expect(pictures[0] == pictures[1], "the window and the tab differ at \(percent)%")
            #expect(!drawn.contains(pictures[0]), "a new reading changed nothing")
            drawn.append(pictures[0])
        }
        for window in [historyWindow, settingsWindow] { delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window)) }
        #expect(historyWindow == nil && settingsWindow == nil)
        try await settle()
        #expect(pages.allSatisfy { $0.object == nil })
    }
}
