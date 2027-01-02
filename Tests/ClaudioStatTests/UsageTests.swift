import AppKit
import Testing
@testable import ClaudioStat
@testable import ClaudioStatStrings

private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
// The strings expected below are English, whatever language this Mac uses.
private let english: Void = UserDefaults.standard.set("en", forKey: "language")
/// Decimals follow the Mac's locale: "0.8" reads "0,8" in Portuguese.
private func local(_ text: String) -> String { text.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".") }

// What's left over whole days to the reset, a partial day counting as one, rounded down.
@Test(arguments: [
    ("2026-09-28T18:00:00Z", 56, "2026-10-01T18:00:00Z", 72.0, 14),  // Mon 18:00, 44 over 3 days
    ("2026-09-29T12:00:00Z", 70, "2026-10-01T18:00:00Z", 54.0, 10),  // Tue 12:00, 30 over 3 days
    ("2026-09-30T18:00:00Z", 90, "2026-10-01T18:00:00Z", 24.0, 10),  // Wed 18:00
    ("2026-10-01T18:00:00Z", 5, "2026-10-08T18:00:00Z", 168.0, 13),  // Thu 18:00 just reset, 95 over 7 days
    ("2026-10-01T12:00:00Z", 80, "2026-10-01T18:00:00Z", 6.0, 20),  // Thu 12:00, the last 6 hours are a day
    ("2026-09-29T18:00:00Z", 65, "2026-10-01T11:00:00Z", 41.0, 17),  // 35 over 1d 17h, 17.5 rounded down
])
func dailyBudgetTable(now: String, week: Int, reset: String, hours: Double, expected: Int) {
    #expect(date(reset).timeIntervalSince(date(now)) == hours * 3600)
    #expect(budget(week: week, resetsAt: date(reset), unit: 86400, now: date(now)) == Double(expected))
}

@Test func hourlyBudget() {
    // 35 over 41 hours is 0.85, rounded down to a tenth.
    #expect(budget(week: 65, resetsAt: date("2026-10-01T11:00:00Z"), unit: 3600, now: date("2026-09-29T18:00:00Z")) == 0.8)
}

@Test func weekUsedUpIsZero() {
    #expect(budget(week: 100, resetsAt: date("2026-10-01T18:00:00Z"), unit: 86400, now: date("2026-09-28T18:00:00Z")) == 0)
    #expect(budget(week: 100, resetsAt: nil, unit: 86400, now: .now) == 0)
    #expect(budget(week: 130, resetsAt: nil, unit: 86400, now: .now) == 0)
}

@Test func missingOrPassedReset() {
    #expect(budget(week: 50, resetsAt: nil, unit: 86400, now: .now) == nil)
    #expect(budget(week: 60, resetsAt: date("2026-10-01T18:00:00Z"), unit: 86400, now: date("2026-10-01T19:00:00Z")) == 40)
}

// Trimmed from a real Claude Code reply to the get_usage control request.
@Test func parsesClaudeCodeReply() throws {
    let line = """
        {"type":"control_response","response":{"subtype":"success","request_id":"1","response":{"session":{"total_cost_usd":0},\
        "subscription_type":"max","rate_limits_available":true,"rate_limits":{\
        "five_hour":{"utilization":27.6,"resets_at":"2026-09-28T17:40:00.203540+00:00","locked_reason":null},\
        "seven_day":{"utilization":58,"resets_at":"2026-10-01T11:00:00+00:00"},"seven_day_sonnet":null,\
        "model_scoped":[{"display_name":"Fable","utilization":7,"resets_at":"2026-10-01T11:00:00+00:00"}]},"behaviors":null}}}
        """
    guard case .ok(let usage) = try #require(parseReply(line)) else { Issue.record("not ok"); return }
    #expect(usage.session == Limit(percent: 27, resetsAt: date("2026-09-28T17:40:00Z")))  // floored, like /usage
    #expect(usage.week == Limit(percent: 58, resetsAt: date("2026-10-01T11:00:00Z")))
    #expect(usage.fable == Limit(percent: 7, resetsAt: date("2026-10-01T11:00:00Z")))
}

// The reset grants as Claude Code reads them. Its get_usage reply has null here so far.
@Test func findsAResetToUse() {
    let now = date("2026-12-24T12:00:00Z")
    func found(_ offer: Any) -> Bool? {
        parseUsage(["five_hour": ["utilization": 42], "cedar_ember": offer], now: now)?.hasReset
    }
    func grant(_ left: Int = 1, paused: Bool = false, ends: Any = "2026-12-31T22:00:00Z") -> [String: Any] {
        ["id": "a", "resets_left": left, "paused": paused, "ends_at": ends]
    }
    #expect(found(NSNull()) == false)
    #expect(found(["eligible": true, "grants": [grant()]]) == true)
    #expect(found(["eligible": true, "grants": [grant(ends: NSNull())]]) == true)
    #expect(found(["eligible": true, "grants": [grant(0), grant(2)]]) == true)
    #expect(found(["eligible": false, "grants": [grant()]]) == false)
    #expect(found(["eligible": true, "grants": [grant(0), grant(paused: true), grant(ends: "2026-12-24T11:00:00Z")]]) == false)
}

@Test func signRightOfTheNumbers() throws {
    let usage = Usage(session: Limit(percent: 54), week: Limit(percent: 6), hasReset: true)
    #expect(barText(usage, showBudget: false, profile: "work").string == "work  S 54%  W 6%  " + resetSign().string)
    #expect(compactText(usage, showBudget: false).map { $0.map { $0.map(\.string) } } == [[["S 54%", "W 6%"], [resetSign().string]]])
    #expect(barText(Usage(hasReset: true), showBudget: false).string == "")
    #expect(keepSeverity(usage, from: Usage(session: Limit(percent: 50))).hasReset == true)
    // The history saved by an earlier version has no hasReset.
    #expect(try JSONDecoder().decode(Usage.self, from: Data(#"{"week":{"percent":6,"locked":false}}"#.utf8)).hasReset == nil)
}

@Test func signFadesWithTheNumbers() throws {
    func opacity(_ text: NSAttributedString) throws -> CGFloat {
        let sign = try #require(text.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        let badge = try #require(sign.image?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        return try #require(badge.colorAt(x: badge.pixelsWide / 4, y: badge.pixelsHigh / 2)).alphaComponent
    }
    #expect(try opacity(resetSign()) > 0.95)
    #expect(abs(try opacity(faded(resetSign(), 0.5)) - 0.5) < 0.05)
}

@Test func parsesEpochResetTimes() {
    #expect(parseDate(1790852400) == date("2026-10-01T11:00:00Z"))
    #expect(parseDate(NSNull()) == nil)
}

@Test func otherRepliesAndLines() {
    #expect(parseReply(#"{"type":"system","subtype":"init"}"#) == nil)
    #expect(parseReply("not json") == nil)
    #expect(parseReply(#"{"type":"control_response","response":{"subtype":"error","error":"x"}}"#) == .failed)
    #expect(parseReply(#"{"type":"control_response","response":{"subtype":"success","response":{"rate_limits_available":false,"rate_limits":null}}}"#) == .signedOut)
    #expect(parseReply(#"{"type":"control_response","response":{"subtype":"success","response":{"rate_limits_available":true,"rate_limits":null}}}"#) == .rateLimited)
    #expect(parseReply(#"{"type":"control_response","response":{"subtype":"success","response":{"rate_limits_available":true}}}"#) == .failed)
}

@Test func missingValuesAreLeftOut() {
    let usage = parseUsage(["five_hour": ["utilization": 42, "resets_at": NSNull()], "model_scoped": []])
    #expect(barText(usage, showPace: true, showBudget: true).string == "S 42%")
    #expect(barText(nil, showPace: true, showBudget: true).string == "")
    #expect(barText(nil, showBudget: false, profile: "claude-work").string == "")
    // Several profiles on: each in turn, one without numbers left out whole.
    #expect(
        joined([
            barText(usage, showBudget: false, profile: "claude"),
            barText(nil, showBudget: false, profile: "claude-work"),
        ]).string == "claude  S 42%")
    let rates = (Rate(unit: 3600), Rate(speed: 1, needed: 0.8, unit: 3600))
    // P comes from the saved history: never on its own, before a reading or without W.
    #expect(barText(nil, rates: rates, showPace: true, showBudget: true).string == "")
    #expect(barText(usage, rates: rates, showPace: true, showBudget: false).string == "S 42%")
    let week = Usage(week: Limit(percent: 18))
    #expect(barText(week, rates: rates, showPace: true, showBudget: true).string == local("W 18%  P 1%  B 0.8%"))
    let daily = (Rate(unit: 86400), Rate(speed: 16, needed: 13, unit: 86400))
    #expect(barText(week, rates: daily, showBudget: true).string == "W 18%  B 13%")
}

@Test func resetsOnTheLine() {
    _ = english
    #expect(span(93600, short: true) == "1d2h")
    #expect(span(3900, short: true) == "1h05")
    #expect(span(420, short: true) == "7m")
    let now = date("2026-09-28T12:00:00Z")
    let usage = Usage(
        session: Limit(percent: 54, resetsAt: now.addingTimeInterval(4380)),
        week: Limit(percent: 6, resetsAt: now.addingTimeInterval(93600)), fable: Limit(percent: 0))
    #expect(barText(usage, showBudget: true, resetsFrom: now).string == "S 54% 1h13  W 6% 1d2h")
    // F once Fable is used, not at 0%.
    var used = usage
    used.fable?.percent = 7
    #expect(barText(used, showBudget: false).string == "S 54%  W 6%  F 7%")
}

@Test func compactOnTwoLines() {
    _ = english
    let now = date("2026-09-28T12:00:00Z")
    let usage = Usage(
        session: Limit(percent: 5, resetsAt: now.addingTimeInterval(15660)),
        week: Limit(percent: 9, resetsAt: now.addingTimeInterval(561600)), fable: Limit(percent: 0))
    let rates = (Rate(unit: 3600), Rate(speed: 1, needed: 1.7, unit: 86400))
    func cells(_ groups: [[[NSAttributedString]]]) -> [[[String]]] { groups.map { $0.map { $0.map(\.string) } } }
    // The grid lines up by column, P over B.
    var used = usage
    used.fable?.percent = 7
    #expect(
        cells(compactText(used, rates: rates, showPace: true, showBudget: true, resetsFrom: now))
            == [[["S 5%", "W 9%"], ["4h21", "F 7%"], ["", "6d12h"]], [["P 1%", local("B 1.7%")]]])
    // B alone sits between the lines, like the profile.
    #expect(
        cells(compactText(usage, rates: rates, showBudget: true, resetsFrom: now, profile: "work"))
            == [[["work"]], [["S 5%", "W 9%"], ["4h21", "6d12h"]], [[local("B 1.7%")]]])
    #expect(cells(compactText(usage, showBudget: false)) == [[["S 5%", "W 9%"]]])
    // P past B is orange, W keeps its own color, B stays plain.
    let fast = (rates.0, Rate(speed: 2, needed: 1.7, unit: 86400))
    #expect(barStats(usage, rates: fast, showPace: true, showBudget: true).map(\.pace) == [.ok, .ok, .fast, .ok])
    #expect(compactText(nil, showBudget: true, profile: "work").isEmpty)
}

// S (5 hours) and W (168) halfway through their windows, so their hands are at 50%. Orange from 45%, red past 50% while
// rising faster than the hand: 20%/h for S, 0.6%/h for W. A high pace alone colors neither.
@Test(
    arguments: [
        (5.0, 0, 30.0, Pace.ok), (5, 44, 30, .ok), (5, 45, nil, .fast), (5, 50, 30, .fast),
        (5, 51, 21, .tooFast), (5, 51, 20, .fast), (5, 51, nil, .fast),
        (168, 0, 5, .ok), (168, 44, 5, .ok), (168, 45, nil, .fast), (168, 50, 5, .fast),
        (168, 51, 0.6, .tooFast), (168, 51, 0.59, .fast), (168, 51, nil, .fast),
    ] as [(Double, Int, Double?, Pace)])
func colorByTheTimeMark(hours: Double, used: Int, speed: Double?, expected: Pace) {
    let now = date("2026-09-28T12:00:00Z"), limit = Limit(percent: used, resetsAt: now.addingTimeInterval(hours / 2 * 3600))
    #expect(markPace(limit, speed: speed, length: hours * 3600, now: now) == expected)
}

@Test func noColorWithoutAComingReset() {
    let now = date("2026-09-28T12:00:00Z")
    #expect(markPace(Limit(percent: 90), speed: 50, length: 5 * 3600, now: now) == .ok)
    #expect(markPace(Limit(percent: 90, resetsAt: now.addingTimeInterval(-60)), speed: 50, length: 5 * 3600, now: now) == .ok)
}

@Test func sessionAndWeekColorByTheirHands() {
    // At noon S is 2 of its 5 hours in and W 97 of its 168: hands at 40% and 57.7%, both passed. S rose 22.5%/h, faster
    // than its hand's 20. W rose 0.5%/h, slower than its hand's 0.6, though that's 4% a working day.
    let samples = [sample("2026-09-28T10:00:00Z", s: 0, w: 59), sample("2026-09-28T12:00:00Z", s: 45, w: 60)]
    let rates = paces(samples.last!.usage, samples: samples, colors: "day", workHours: 8, now: date("2026-09-28T12:00:00Z"))
    #expect(rates.session.mark == .tooFast && rates.week.mark == .fast)
}

// P against B: orange past it, red 10 points past it.
@Test func paceAgainstTheBudget() {
    let now = date("2026-09-28T18:00:00Z")
    let daily = budget(week: 56, resetsAt: date("2026-10-01T18:00:00Z"), unit: 86400, now: now)!  // 44% over 3 days: 14 %/day
    func day(_ speed: Double?) -> Pace { Rate(speed: speed, needed: daily, unit: 86400).pace }
    #expect(day(14) == .ok)
    #expect(day(15) == .fast)
    #expect(day(25) == .tooFast)
    #expect(day(nil) == .ok)
}

private let reset = date("2026-09-28T15:00:00Z")  // session window 10:00 to 15:00
private func sample(_ time: String, s: Int, sReset: Date = reset, w: Int = 60) -> Sample {
    Sample(
        at: date(time),
        usage: Usage(
            session: Limit(percent: s, resetsAt: sReset),
            week: Limit(percent: w, resetsAt: date("2026-10-01T11:00:00Z"))))
}

@Test func speedOverLastHalfHour() {
    let samples = [
        sample("2026-09-28T11:20:00Z", s: 5), sample("2026-09-28T11:28:00Z", s: 10),
        sample("2026-09-28T11:45:00Z", s: 18), sample("2026-09-28T12:00:00Z", s: 30),
    ]
    // From the 11:28 reading (the last one before 11:30): 20 points in 32 minutes.
    #expect(speed(samples, \.session, length: 5 * 3600, window: 1800, unit: 3600) == 37.5)
}

@Test func speedAfterAPause() {
    // Paused from 04:00 to 12:00: the 4 points spread over all 8 hours, not the last one.
    let samples = [sample("2026-09-28T04:00:00Z", s: 0, w: 56), sample("2026-09-28T12:00:00Z", s: 0, w: 60)]
    #expect(speed(samples, \.week, length: 7 * 86400, window: 3600, unit: 86400) == 12)
}

@Test func speedNeedsAnOlderReading() {
    #expect(
        speed(
            [sample("2026-09-28T11:55:00Z", s: 18), sample("2026-09-28T12:00:00Z", s: 30)],
            \.session, length: 5 * 3600, window: 1800, unit: 3600) == nil)
    #expect(speed([], \.session, length: 5 * 3600, window: 1800, unit: 3600) == nil)
}

@Test func speedFromTenMinutesUntilTheWindowFills() {
    // No reading from 11:30 yet: the oldest, 15 minutes back, stands in. 12 points in 15 minutes.
    let samples = [sample("2026-09-28T11:45:00Z", s: 18), sample("2026-09-28T11:52:00Z", s: 24), sample("2026-09-28T12:00:00Z", s: 30)]
    #expect(speed(samples, \.session, length: 5 * 3600, window: 1800, unit: 3600) == 48)
}

@Test func speedIgnoresThePreviousWindow() {
    let samples = [
        sample("2026-09-28T11:00:00Z", s: 90, sReset: date("2026-09-28T10:00:00Z")),
        sample("2026-09-28T12:00:00Z", s: 30),
    ]
    #expect(speed(samples, \.session, length: 5 * 3600, window: 1800, unit: 3600) == nil)
}

@Test func speedFromZeroWhenTheWindowJustStarted() {
    // Session began 10 minutes ago, so its whole 12% counts against the half hour.
    let samples = [
        sample("2026-09-28T09:00:00Z", s: 80, sReset: date("2026-09-28T09:30:00Z")),
        sample("2026-09-28T10:10:00Z", s: 12),
    ]
    #expect(speed(samples, \.session, length: 5 * 3600, window: 1800, unit: 3600) == 24)
}

@Test func weekPaceAgainstTheBudget() {
    // The last reading at least an hour old is 10:30, so the 1 point spreads over 1.5 hours.
    let samples = [sample("2026-09-28T10:30:00Z", s: 0, w: 59), sample("2026-09-28T12:00:00Z", s: 0, w: 60)]
    let usage = samples.last!.usage, now = date("2026-09-28T12:00:00Z")  // 40% left over 71h
    let day = paces(usage, samples: samples, colors: "day", now: now).week
    #expect(day.speed == 16 && day.needed == 13 && day.pace == .fast)  // 40 over 3 days
    let hour = paces(usage, samples: samples, colors: "hour", now: now).week
    #expect(hour.needed == 0.5 && hour.pace == .fast)  // 40 over 71 hours, 0.56 rounded down
}

@Test func workingTimeScalesTheWeek() {
    // Same readings as above: 1 point over 1.5 hours, 40% left over 71h.
    let samples = [sample("2026-09-28T10:30:00Z", s: 0, w: 59), sample("2026-09-28T12:00:00Z", s: 0, w: 60)]
    let usage = samples.last!.usage, now = date("2026-09-28T12:00:00Z")
    let day = paces(usage, samples: samples, colors: "day", workHours: 8, now: now)
    #expect(abs(day.week.speed! - 16.0 / 3) < 1e-9 && day.week.needed == 13 && day.week.pace == .ok)  // days stay days
    let hour = paces(usage, samples: samples, colors: "hour", workHours: 8, now: now).week
    #expect(hour.needed == 1.6 && hour.pace == .ok)  // 40 over the 24 working hours in 71h (23.7 rounded up)
}

@Test func paceIsTheLastHour() {
    let samples = [
        sample("2026-09-28T10:30:00Z", s: 0, w: 58), sample("2026-09-28T11:00:00Z", s: 0, w: 60),
        sample("2026-09-28T11:30:00Z", s: 0, w: 61), sample("2026-09-28T12:00:00Z", s: 0, w: 62),
    ]
    let usage = samples.last!.usage, now = date("2026-09-28T12:00:00Z")
    #expect(paces(usage, samples: samples, colors: "hour", now: now).week.speed == 2)  // 60 to 62 since 11:00
    #expect(paces(usage, samples: samples, colors: "day", now: now).week.speed == 48)
    #expect(paces(usage, samples: Array(samples.suffix(2)), colors: "day", now: now).week.speed == 48)  // 1 point in half an hour
}

@Test func fadeRedrawsSeldomInSmallSteps() {
    #expect(fadeStep >= 0.25)
    let steps = stride(from: 0, through: fadeLength, by: fadeStep).map { fade(at: Date(timeIntervalSinceReferenceDate: $0)) }
    #expect(abs(steps.max()! - 1) < 0.001 && abs(steps.min()! - 0.4) < 0.001)
    #expect(zip(steps, steps.dropFirst()).allSatisfy { abs($0 - $1) < 0.16 })
}

// Trimmed from real Claude Code transcripts: one line per entry, newest last.
@Test func thinkingFromTheTranscriptTail() {
    let prompt = #"{"type":"user","message":{"role":"user","content":"Fix the menu"}}"#
    let result = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok","tool_use_id":"t1"}]}}"#
    let thought = #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":""}],"stop_reason":"tool_use"}}"#
    let call = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}],"stop_reason":"tool_use"}}"#
    let done = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}],"stop_reason":"end_turn"}}"#
    let esc = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
    let note = #"{"type":"attachment","attachment":{}}"#
    #expect(thinking([prompt, note].joined(separator: "\n")) == true)  // entries without a message don't count
    #expect(thinking([call, result].joined(separator: "\n")) == true)
    #expect(thinking([result, thought].joined(separator: "\n")) == true)
    #expect(thinking([thought, call].joined(separator: "\n")) == false)
    #expect(thinking([prompt, thought, done].joined(separator: "\n")) == false)
    #expect(thinking([prompt, esc].joined(separator: "\n")) == false)
    #expect(thinking("{\"cut off") == nil)
}

// A tool result bigger than 64 KB fills the tail read first, which then decides nothing: the last megabyte does.
@Test func thinkingPastABigToolResult() throws {
    let done = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}],"stop_reason":"end_turn"}}"#
    let big =
        #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":""# + String(repeating: "x", count: 100_000)
        + #"","tool_use_id":"t1"}]}}"#
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    try (done + "\n" + big + "\n").write(to: file, atomically: true, encoding: .utf8)
    #expect(thinking(String(big.suffix(1 << 16))) == nil)
    #expect(thinking(atPath: file.path))
    try (big + "\n" + done + "\n").write(to: file, atomically: true, encoding: .utf8)
    #expect(!thinking(atPath: file.path))
}

// A terminal's claude, started by a shell, counts. One started by this app itself doesn't.
@Test func seesClaudeCodeStartedElsewhere() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = folder.appending(path: "claude")
    // A copy, not a symlink: a process is named after the file a symlink points to.
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: fake)
    let before = claudeCodeRunning()  // a real one may be open on this Mac
    let own = try Process.run(fake, arguments: ["2"])
    defer { own.terminate() }
    #expect(claudeCodeRunning() == before)
    // "; :" keeps the shell from exec'ing it, so the shell is its parent.
    let shell = try Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", #""$0" 2; :"#, fake.path])
    defer { shell.terminate() }
    Thread.sleep(forTimeInterval: 0.3)
    #expect(claudeCodeRunning())
}

@Test func barColorsSessionAndWeekOnly() {
    let rates = (Rate(unit: 3600, mark: .fast), Rate(speed: 30, needed: 13, unit: 86400, mark: .tooFast))
    let bar = barText(Usage(session: Limit(percent: 30), week: Limit(percent: 60), fable: Limit(percent: 7)), rates: rates, showBudget: false)
    func color(_ text: String) -> NSColor? {
        bar.attribute(.foregroundColor, at: (bar.string as NSString).range(of: text).location, effectiveRange: nil) as? NSColor
    }
    #expect(bar.string == "S 30%  W 60%  F 7%")
    // The letters dimmed, the values in their color.
    #expect(color("S") == .barDim)
    #expect(color("30%") == .systemOrange)
    #expect(color("60%") == .systemRed)
    #expect(color("7%") == .labelColor)  // else dimmed like a template on the displays not in use
    #expect(color("  ") == .labelColor)
}

// Trimmed from a real reply: locked_reason on each window, severity in the limits list.
@Test func parsesWarnings() {
    _ = english
    let usage = parseUsage([
        "five_hour": ["utilization": 97, "resets_at": "2026-09-28T23:00:00.881496+00:00", "locked_reason": NSNull()],
        "seven_day": ["utilization": 100, "resets_at": "2026-10-01T11:00:00+00:00", "locked_reason": "weekly_limit"],
        "model_scoped": [["display_name": "Fable", "utilization": 0, "resets_at": "2026-10-01T11:00:00+00:00"]],
        "limits": [
            ["kind": "session", "severity": "warning"], ["kind": "weekly_all", "severity": "normal"],
            ["kind": "weekly_scoped", "severity": "normal", "scope": ["model": ["display_name": "Fable"]]],
        ],
    ])
    #expect(usage?.session?.severity == "warning")
    #expect(usage?.session?.locked == false)
    #expect(usage?.week?.locked == true)
    #expect(usage?.fable?.severity == "normal")
    // An hour before the session resets, 80% of it has gone by: 97% is ahead of that.
    let hourBefore = ISO8601DateFormatter().date(from: "2026-09-28T22:00:00Z")!
    #expect(warning(usage, now: hourBefore) == "Session limit: warning")
    #expect(warning(Usage(session: Limit(percent: 10, severity: "normal"))) == nil)
    // Claude flags the week at 82% with 15 hours left, but 91% of it has gone by.
    let week = Limit(percent: 82, resetsAt: hourBefore.addingTimeInterval(15 * 3600), severity: "warning")
    #expect(warning(Usage(week: week), now: hourBefore) == nil)
    #expect(warning(Usage(week: Limit(percent: 100, locked: true))) == "Week limit reached")
}

@Test func keepsSeverityWithinTheSameWindow() {
    let old = Usage(session: Limit(percent: 90, resetsAt: reset, severity: "warning"))
    #expect(keepSeverity(Usage(session: Limit(percent: 92, resetsAt: reset)), from: old).session?.severity == "warning")
    #expect(keepSeverity(Usage(session: Limit(percent: 92, resetsAt: reset, severity: "normal")), from: old).session?.severity == "normal")
    let after = Usage(session: Limit(percent: 2, resetsAt: reset.addingTimeInterval(5 * 3600)))
    #expect(keepSeverity(after, from: old).session?.severity == nil)
}

@Test func spans() {
    _ = english
    #expect(span(2 * 3600 + 13 * 60) == "2h 13m")
    #expect(span(3 * 86400 + 18 * 3600 + 59) == "3d 18h")
    #expect(span(7 * 60) == "7m")
    #expect(span(-5) == "0m")
}

@Test func noticesWhenALimitIsReached() {
    _ = english
    let now = date("2026-09-28T12:00:00Z"), reset = date("2026-09-28T14:13:00Z")
    let before = Usage(session: Limit(percent: 97, resetsAt: reset), week: Limit(percent: 50))
    let after = Usage(session: Limit(percent: 100, resetsAt: reset, locked: true), week: Limit(percent: 50))
    let found = notices(from: before, to: after, now: now)
    #expect(found.map(\.id) == ["reached-session", "reset-session"])
    #expect(found[0].title == "Session limit reached" && found[0].body == "Resets in 2h 13m.")
    #expect(found[1].title == "Session limit reset" && found[1].at == reset && found[1].body == "You can use Claude again.")
    #expect(notices(from: after, to: after, now: now).isEmpty)  // no repeats while it stays reached
}

@Test func noticesWhenTheWeekCrossesAMark() {
    _ = english
    let now = date("2026-09-28T12:00:00Z"), reset = date("2026-10-01T16:00:00Z")  // 3d 4h away
    func week(_ percent: Int) -> Usage { Usage(week: Limit(percent: percent, resetsAt: reset)) }
    #expect(notices(from: week(79), to: week(80), now: now).map(\.title) == ["Week at 80%"])
    #expect(notices(from: week(79), to: week(80), now: now).first?.body == "20% left, resets in 3d 4h.")
    #expect(notices(from: week(79), to: week(93), now: now).map(\.title) == ["Week at 90%"])  // the highest mark only
    #expect(notices(from: week(80), to: week(85), now: now).isEmpty)
    // A new window (another reset time) starting high is not a crossing.
    let next = Usage(week: Limit(percent: 85, resetsAt: reset.addingTimeInterval(7 * 86400)))
    #expect(notices(from: week(10), to: next, now: now).isEmpty)
    // Running out is its own notice, not also a mark.
    let out = Usage(week: Limit(percent: 100, resetsAt: reset, locked: true))
    #expect(notices(from: week(85), to: out, now: now).map(\.kind) == [.reached, .reset])
}

// ~/.claude comes back only once every profile is gone, so "remove all, then Add" reconnects it.
@Test func nextProfileFolder() {
    #expect(nextProfile(after: [], home: "/u") == "")
    #expect(nextProfile(after: [""], home: "/u") == "/u/.claude-2")
    #expect(nextProfile(after: ["/u/.claude-2"], home: "/u") == "/u/.claude-3")
    #expect(nextProfile(after: ["", "/u/.claude-3", "/u/.claude-work"], home: "/u") == "/u/.claude-2")
}

@Test func oneMinuteSlowsWhileNothingMoves() {
    #expect(refreshEvery(60, quiet: 14 * 60) == 60)
    #expect(refreshEvery(60, quiet: 15 * 60) == 180)
    #expect(refreshEvery(300, quiet: 3600) == 300)
}

@Test func profilesSwitchedOn() {
    #expect(shownProfiles(["", "/a", "/b"], on: ["/b", ""]) == ["", "/b"])
    // A removed profile left on is not shown, and with none on the first is.
    #expect(shownProfiles(["", "/a"], on: ["/gone"]) == [""])
    #expect(shownProfiles([], on: []) == [])
}
