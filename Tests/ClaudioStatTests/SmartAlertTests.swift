import AppKit
import Testing
@testable import ClaudioStat
@testable import ClaudioStatStrings

private let hour: TimeInterval = 3600
private let english: Void = UserDefaults.standard.set("en", forKey: "language")
/// Thursday 12 November 2026, 08:00.
private let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
private func at(_ minutes: Double) -> Date { morning.addingTimeInterval(minutes * 60) }

/// The session resets at 12:00 and the week in 3 days unless told otherwise.
private func reading(_ minutes: Double, _ session: Int, _ week: Int = 20, resets: Double = 4, weekResets: Double = 72) -> Sample {
    Sample(
        at: at(minutes),
        usage: Usage(
            session: Limit(percent: session, resetsAt: at(resets * 60), severity: "normal"),
            week: Limit(percent: week, resetsAt: at(weekResets * 60), severity: "normal")))
}

/// A reading every 3 minutes: so many percent in the first half hour and so many in the second.
private func readings(_ start: Int, _ first: Double, _ second: Double, resets: Double = 4) -> [Sample] {
    stride(from: 0.0, through: 60, by: 3).map { reading($0, start + Int($0 <= 30 ? first * $0 / 30 : first + second * ($0 - 30) / 30), resets: resets) }
}

/// So many hours in which so much was used, all before 08:00.
private func hours(_ count: Int, _ used: Int, week: Int = 0) -> [HourUse] {
    (0..<count).map { HourUse(start: at(Double($0 - count) * 60), session: used, week: week, reset: at(72 * 60)) }
}

private func keys(_ samples: [Sample], _ hours: [HourUse] = [], _ level: Sensitivity = .low) -> [String] {
    smartAlerts(samples, hours, level, now: samples.last?.at ?? morning).map(\.key)
}

// MARK: Thresholds

@Test func aSessionThatRunsOutWellBeforeItsReset() {
    _ = english
    // 72% after 08:00 to 09:00 at 24% an hour: out in 67 to 73 minutes, 3 hours before the reset.
    let samples = readings(48, 12, 12)
    #expect(keys(samples) == ["out-session"])
    #expect(keys(readings(45, 12, 12)) == [], "69% is too little for Low")
    #expect(keys(readings(45, 12, 12), [], .medium) == ["out-session"])
    #expect(keys(readings(48, 12, 12, resets: 2.9)) == [], "less than an hour before the reset")
    let notice = smartAlerts(samples, [], .low, now: at(60)).first?.notice
    #expect(notice?.title == "Session may run out before its reset")
    #expect(notice?.body == "Estimate, if you keep this rate: runs out in 1h 0m to 1h 20m. Resets in 3h 0m.")
}

@Test func oneReadingAloneIsNotARunOut() {
    // Slow until one long answer in the last 3 minutes.
    var samples = readings(60, 3, 3)
    samples[samples.count - 1] = reading(60, 85)
    #expect(!keys(samples, [], .medium).contains("out-session"))
    samples.append(reading(63, 88))
    #expect(keys(samples, [], .medium).first == "out-session")
}

@Test func aWeekThatRunsOutWellBeforeItsReset() {
    // 1% an hour for two days, 60% used and 72 hours to go.
    let samples = [reading(-3, 10, 60), reading(0, 10, 60)]
    #expect(keys(samples, hours(48, 0, week: 1)) == ["out-week"])
    #expect(keys(samples, hours(20, 0, week: 1)) == [], "less than a day of readings")
    #expect(keys([reading(-3, 10, 45), reading(0, 10, 45)], hours(48, 0, week: 1)) == [], "45% used")
}

@Test func useThatSpeedsUp() {
    #expect(keys(readings(0, 5, 20)) == ["faster"])
    #expect(keys(readings(0, 5, 19)) == [], "14% more")
    #expect(keys(readings(0, 8, 23)) == [], "less than 3 times as much")
    #expect(keys(readings(0, 5, 15), [], .medium) == ["faster"] && keys(readings(0, 5, 13), [], .high) == ["faster"])
    #expect(smartAlerts(readings(0, 5, 20), [], .low, now: at(60)).first?.notice.body == "20% in the last 30 minutes, 5% in the 30 before.")
}

@Test func anHourFarOverTheUsualOne() {
    #expect(keys(readings(0, 15, 15), hours(21, 10)) == ["high"])
    #expect(keys(readings(0, 15, 15), hours(20, 10)) == [], "19 hours to compare with, as the last one is still running")
    #expect(keys(readings(0, 15, 14), hours(21, 9)) == [] && keys(readings(0, 15, 15), hours(21, 11)) == [])
    #expect(smartAlerts(readings(0, 15, 15), hours(21, 10), .low, now: at(60)).first?.notice.body == "30% in the last hour. Your usual is 10%.")
}

@Test func aResetThatIsNear() {
    let samples = [reading(0, 85, resets: 0.55), reading(3, 85, resets: 0.55)]
    #expect(keys(samples) == ["near-session"])
    #expect(keys([reading(0, 85, resets: 0.6), reading(3, 85, resets: 0.6)]) == [], "33 minutes to go")
    #expect(keys([reading(0, 79, resets: 0.5), reading(3, 79, resets: 0.5)]) == [])
    #expect(keys([reading(0, 10, 85, weekResets: 23), reading(3, 10, 85, weekResets: 23)]) == ["near-week"])
    #expect(smartAlerts(samples, [], .low, now: at(3)).first?.notice.body == "15% left. Resets in 30m.")
}

@Test func nothingOnceALimitIsReached() {
    var samples = readings(48, 12, 12)
    let latest = samples.count - 1
    samples[latest].usage.week?.locked = true
    #expect(keys(samples) == [])
}

// MARK: When they are sent

/// The app on a folder of its own, as a launch finds it, keeping what it would send.
@MainActor private final class Launch {
    let app = AppDelegate()
    var sent: [Notice] = []

    init(_ folder: URL, level: String? = nil, profiles: [String] = [""]) {
        _ = english
        app.defaults = UserDefaults(suiteName: folder.appending(path: "settings").path)!
        app.defaults.register(defaults: AppDelegate.settings)
        app.defaults.set(profiles, forKey: "profileList")
        if let level { app.defaults.set(level, forKey: "smartAlerts") }
        app.store = UsageStore(file: folder.appending(path: "usage-history.json"))
        app.deliver = { [weak self] notices, _ in self?.sent += notices }
        profiles.forEach(app.load)
    }

    func read(_ samples: [Sample], _ profile: String = "") {
        for sample in samples { app.apply(.ok(sample.usage), to: profile, now: sample.at) }
    }
    var ids: [String] { sent.map(\.id) }
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "claudiostat-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@MainActor @Test func theFirstReadingAfterTheUpdateIsQuiet() throws {
    let folder = try temporaryFolder(), saved = readings(48, 12, 12)
    UserDefaults(suiteName: folder.appending(path: "settings").path)!.set(try JSONEncoder().encode(saved.dropLast(2)), forKey: "history")
    let launch = Launch(folder)
    launch.read([saved[saved.count - 2]])
    #expect(launch.ids.isEmpty)
    launch.read([saved[saved.count - 1]])
    #expect(launch.ids == ["smart-out-session"])
}

@MainActor @Test func theFirstReadingAfterAGapIsQuiet() throws {
    let launch = Launch(try temporaryFolder())
    launch.read([reading(0, 40, resets: 1), reading(3, 41, resets: 1)])
    // 36 minutes later 85% is used and the reset is near.
    launch.read([reading(39, 85, resets: 1)])
    #expect(launch.ids.isEmpty)
    launch.read([reading(42, 85, resets: 1)])
    #expect(launch.ids == ["smart-near-session"])
}

@MainActor @Test func onceForALimitWindowAlsoAfterARestart() throws {
    let folder = try temporaryFolder(), first = Launch(folder, level: "high")
    first.read(readings(20, 10, 10, resets: 5))
    #expect(first.ids == ["smart-out-session"])
    // Still on its way out, long after the cooldown.
    let more = stride(from: 63.0, through: 180, by: 3).map { reading($0, 40 + Int(($0 - 60) / 3), resets: 5) }
    first.read(Array(more.prefix(20)))
    let second = Launch(folder)
    second.read(Array(more.dropFirst(20)))
    #expect((first.ids + second.ids).filter { $0 == "smart-out-session" }.count == 1, "\(first.ids) \(second.ids)")
    // The next session is another window.
    second.read(stride(from: 303.0, through: 363, by: 3).map { reading($0, Int(($0 - 303) / 1.5), resets: 10) })
    #expect(second.ids.last == "smart-out-session")
}

@MainActor @Test func alertsKeepTheirDistance() throws {
    let launch = Launch(try temporaryFolder())
    launch.read(readings(0, 5, 20))
    #expect(launch.ids == ["smart-faster"])
    // The week's reset comes within a day and 80% was used all along: that waits for the hour to be over.
    let more = stride(from: 63.0, through: 126, by: 3).map { reading($0, 25, 85, weekResets: 20) }
    launch.app.defaults.set(false, forKey: "notifyWeek")
    launch.read(more.filter { $0.at < launch.lastAlert.addingTimeInterval(hour) })
    #expect(launch.ids == ["smart-faster"], "the last alert is not an hour old")
    launch.read(more.filter { $0.at >= launch.lastAlert.addingTimeInterval(hour) })
    #expect(launch.ids == ["smart-faster", "smart-near-week"])
}

@MainActor @Test func aLimitThatRunsOutDoesNotWait() throws {
    let launch = Launch(try temporaryFolder())
    // Speeding up at 45%, full 57 minutes later.
    launch.read(readings(20, 5, 20) + stride(from: 63.0, through: 117, by: 3).map { reading($0, 45 + Int($0 - 60) * 55 / 57) })
    #expect(launch.ids == ["smart-faster", "smart-out-session"])
    #expect(launch.sent.count == 2 && (launch.app.usage?.session?.percent ?? 0) == 100)
}

@MainActor @Test func aClockThatRanAheadDoesNotSilenceTheAlerts() throws {
    let launch = Launch(try temporaryFolder())
    launch.app.defaults.set(["": ["last": at(400 * 1440)]], forKey: "smartSent")
    launch.read(readings(0, 5, 20))
    #expect(launch.ids == ["smart-faster"])
}

extension Launch {
    var lastAlert: Date { (app.defaults.dictionary(forKey: "smartSent") as? [String: [String: Date]])?[""]?["last"] ?? .distantPast }
}

@MainActor @Test func aPercentAlertWinsAndStaysAsItWas() throws {
    // The week passes 80% on the reading at 57 minutes, which also is the first at which the session runs out too early.
    var samples = readings(48, 12, 12)
    for index in samples.indices { samples[index].usage.week?.percent = index < 19 ? 79 : 80 }
    let smart = Launch(try temporaryFolder()), off = Launch(try temporaryFolder(), level: "off")
    for launch in [smart, off] { launch.read(samples.dropLast()) }
    #expect(smart.sent == off.sent && smart.ids == ["week"])
    smart.read(samples.suffix(1))
    #expect(smart.ids == ["week", "smart-out-session"], "the session's comes with the next reading")
    // Switched off, it leaves the way free.
    let quiet = Launch(try temporaryFolder())
    quiet.app.defaults.set(false, forKey: "notifyWeek")
    quiet.read(samples)
    #expect(quiet.ids.contains("smart-out-session"))
}

@MainActor @Test func offAndOldAnswersSendNothing() throws {
    let off = Launch(try temporaryFolder(), level: "off"), old = Launch(try temporaryFolder())
    off.read(readings(48, 12, 12))
    old.read(
        readings(48, 12, 12).map {
            var sample = $0
            sample.usage.session?.severity = nil
            sample.usage.week?.severity = nil
            return sample
        })
    #expect(off.ids.isEmpty && old.ids.isEmpty)
}

@MainActor @Test func profilesAlertOnTheirOwn() throws {
    let launch = Launch(try temporaryFolder(), profiles: ["", "/work"])
    launch.read(readings(48, 12, 12))
    launch.read(readings(48, 12, 12), "/work")
    #expect(launch.ids == ["smart-out-session", "smart-out-session-/work"])
    #expect(launch.sent[1].title == "work · Session may run out before its reset")
    // A profile that starts over also forgets what it was told.
    launch.app.forgetReadings("/work")
    let sent = launch.app.defaults.dictionary(forKey: "smartSent")
    #expect(sent?[""] != nil && sent?["/work"] == nil)
}

@Test func smartAlertsHaveTheirOwnSwitch() throws {
    let settings = UserDefaults(suiteName: try temporaryFolder().appending(path: "settings").path)!
    settings.set("off", forKey: "smartAlerts")
    settings.set(true, forKey: "notifyWeek")
    settings.set(false, forKey: "notifyReset")
    #expect(!NoticeKind.smart.isOn(settings) && NoticeKind.week.isOn(settings) && !NoticeKind.reset.isOn(settings))
    settings.set("medium", forKey: "smartAlerts")
    #expect(NoticeKind.smart.isOn(settings))
}
