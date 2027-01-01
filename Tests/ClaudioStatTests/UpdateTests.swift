import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ClaudioStat

@Test(arguments: [
    ("0.1.3", "0.1.2", true),
    ("0.1.10", "0.1.9", true),  // numeric, not alphabetical
    ("1.0.0", "0.9.9", true),
    ("0.1.2", "0.1.2", false),
    ("0.1.1", "0.1.2", false),
    ("0.12.0", "0.12.0-widgets-beta.1", true),  // the release after its betas
    ("0.12.0-widgets-beta.1", "0.12.0", false),
    ("0.12.0-widgets-beta.2", "0.12.0-widgets-beta.1", true),
    ("0.12.0-widgets-beta.10", "0.12.0-widgets-beta.2", true),
    ("0.11.2", "0.12.0-widgets-beta.1", false),  // a fix on main isn't offered to the beta
])
func newerVersion(remote: String, local: String, expected: Bool) {
    #expect(isNewer(remote, than: local) == expected)
}

@Test func betaFindsTheNewestRelease() {
    let list = #"[{"tag_name": "v0.11.5"}, {"tag_name": "v0.12.0-widgets-beta.10"}, {"tag_name": "v0.12.0-widgets-beta.9"}]"#
    #expect(newestVersion(inReleases: Data(list.utf8)) == "0.12.0-widgets-beta.10")
    #expect(newestVersion(inReleases: Data(#"[{"tag_name": "v0.12.0-widgets-beta.3"}, {"tag_name": "v0.12.0"}]"#.utf8)) == "0.12.0")
    #expect(newestVersion(inReleases: Data(#"{"message": "API rate limit exceeded"}"#.utf8)) == nil)
    #expect(isBeta("0.12.0-widgets-beta.1") && !isBeta("0.12.0"))
}

/// One person's Mac: the settings that stay between versions.
@MainActor private struct Person {
    let defaults = UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "claudiostat-\(UUID().uuidString)").path)!

    func launch(_ version: String) { rememberBeta(version, defaults) }
    var hasSwitch: Bool {
        func height(_ defaults: UserDefaults) -> CGFloat { NSHostingView(rootView: AboutView().defaultAppStorage(defaults)).fittingSize.height }
        return height(defaults) > height(Person().defaults)
    }
    /// What the update check offers to `version`. GitHub never calls a pre-release its latest.
    func offered(to version: String, released: String, betas: [String]) async -> String? {
        let found = await latestRelease(checksBetas: checksBetas(defaults)) { url in
            url.host() == "api.github.com"
                ? try? JSONSerialization.data(withJSONObject: ([released] + betas).map { ["tag_name": "v\($0)"] })
                : url.path().hasSuffix("latest/download/latest.json") ? Data(#"{"version": "\#(released)"}"#.utf8) : nil
        }
        return found.flatMap { isNewer($0.version, than: version) ? $0.version : nil }
    }
}

@MainActor @Test func onceABetaRanTheSwitchStays() async {
    _ = NSApplication.shared
    let person = Person(), next = ["0.14.0-beta.2", "0.15.0-beta.1"]
    person.launch("0.14.0-beta.1")
    #expect(checksBetas(person.defaults) && person.hasSwitch)
    #expect(await person.offered(to: "0.14.0-beta.1", released: "0.13.0", betas: [next[0]]) == next[0])
    #expect(await person.offered(to: "0.14.0-beta.1", released: "0.14.0", betas: [next[0]]) == "0.14.0", "its final version")
    person.launch("0.14.0")
    #expect(checksBetas(person.defaults) && person.hasSwitch, "on in the final version too")
    #expect(await person.offered(to: "0.14.0", released: "0.14.0", betas: next) == next[1])

    person.defaults.set(false, forKey: "checkBetas")
    for version in ["0.14.0", "0.15.0-beta.1", "0.15.0"] {
        person.launch(version)
        #expect(!checksBetas(person.defaults) && person.hasSwitch, "off stays off, and in sight")
    }
    #expect(await person.offered(to: "0.14.0", released: "0.14.0", betas: next) == nil)
    #expect(await person.offered(to: "0.14.0-beta.1", released: "0.14.0", betas: next) == "0.14.0")
}

@MainActor @Test func whoNeverRanABetaIsNeverOfferedOne() async {
    _ = NSApplication.shared
    let person = Person()
    for version in ["0.13.0", "0.14.0"] { person.launch(version) }
    #expect(person.defaults.object(forKey: "checkBetas") == nil && !checksBetas(person.defaults) && !person.hasSwitch)
    #expect(await person.offered(to: "0.13.0", released: "0.13.0", betas: ["0.14.0-beta.1"]) == nil)
    #expect(await person.offered(to: "0.13.0", released: "0.14.0", betas: ["0.15.0-beta.1"]) == "0.14.0")
}

@Test func releaseNotesOfTheVersionsAfterThisOne() {
    let json = Data(
        #"""
        {"version": "0.13.0", "notes": [
          {"version": "0.13.0", "date": "2027-01-10", "en": ["Thirteen"], "fr": ["Treize"]},
          {"version": "0.12.1", "en": ["Twelve one"]},
          {"version": "0.12.0", "date": "2026-12-21", "en": ["Twelve"], "fr": ["Douze"]}]}
        """#.utf8)
    #expect(
        releaseNotes(in: json, after: "0.12.0", upTo: "0.13.0", language: "fr") == [
            ReleaseNote(version: "0.13.0", date: "2027-01-10", lines: ["Treize"]),
            ReleaseNote(version: "0.12.1", date: nil, lines: ["Twelve one"]),  // English when the language is missing
        ])
    #expect(releaseNotes(in: json, after: "0.11.1", upTo: "0.12.1", language: "en").map(\.version) == ["0.12.1", "0.12.0"])
    // A release from before the notes, or none fetched.
    #expect(releaseNotes(in: Data(#"{"version": "0.13.0"}"#.utf8), after: "0.12.0", upTo: "0.13.0", language: "en").isEmpty)
    #expect(releaseNotes(in: nil, after: "0.12.0", upTo: "0.13.0", language: "en").isEmpty)
}

@Test func updateCheckSchedule() {
    let now = Date.now, hour: TimeInterval = 3600, day = 24 * hour
    #expect(updateCheckIsDue(last: nil, every: day, now: now))
    #expect(!updateCheckIsDue(last: nil, every: 0, now: now))
    #expect(!updateCheckIsDue(last: now - 23 * hour, every: day, now: now))
    #expect(updateCheckIsDue(last: now - 25 * hour, every: day, now: now))
    #expect(!updateCheckIsDue(last: now - 6 * day, every: 7 * day, now: now))
    #expect(updateCheckIsDue(last: now - 7 * day, every: 7 * day, now: now))
}

@MainActor @Test func menuImagesShowOnMacOS27() {
    guard #available(macOS 27, *) else { return }
    let icon = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    icon.image = NSImage(size: NSSize(width: 16, height: 16))
    let parent = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    parent.submenu = NSMenu()
    parent.submenu?.addItem(icon)
    let menu = NSMenu()
    menu.addItem(parent)
    showImages(menu)
    #expect(icon.value(forKey: "preferredImageVisibility") as? Int == 1)
    #expect(parent.value(forKey: "preferredImageVisibility") as? Int == 0)  // no image, left to AppKit
}

@Test func hourlyIsForBetasUntilItIsPicked() {
    let defaults = UserDefaults(suiteName: "hourly-test")!
    defer { defaults.removePersistentDomain(forName: "hourly-test") }
    #expect(offersHourly("1.0.0-beta.1", defaults) && !offersHourly("1.0.0", defaults))
    setUpdateEvery(3600, in: defaults)
    #expect(defaults.integer(forKey: "updateEvery") == 3600 && offersHourly("1.0.0", defaults))
    setUpdateEvery(86400, in: defaults)
    #expect(defaults.integer(forKey: "updateEvery") == 86400 && offersHourly("1.0.0", defaults))
}
