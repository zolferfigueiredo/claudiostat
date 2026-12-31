import AppKit
import ClaudioStatStrings
import SwiftUI

// Not in main.swift: what stands there exists only once main has run, which tests never do.
let delegate = AppDelegate()

/// Built when Settings or About opens, and let go when it closes, so its views don't stay in memory.
var settingsWindow: NSWindow?

func makeSettingsWindow() -> NSWindow {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    // The window takes each tab's size as it shows.
    func add(_ key: String, _ symbol: String, width: CGFloat = 480, _ view: some View) {
        let page = NSHostingController(rootView: view.frame(width: width))
        page.sizingOptions = .preferredContentSize
        page.title = tr(key)
        let item = NSTabViewItem(viewController: page)
        item.identifier = key
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        tabs.addTabViewItem(item)
    }
    add("general", "gearshape", GeneralSettings())
    add("menu_bar", "menubar.rectangle", MenuBarSettings())
    // The view of the Usage history window, at its width.
    add("history_tab", "chart.bar", width: HistoryView.width, HistoryView())
    // Unchanged otherwise, so only a new language draws it again.
    add("about_tab", "info.circle", Redrawn { AboutView().id(Language.current) })
    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.toolbarStyle = .preference
    window.isReleasedWhenClosed = false
    window.delegate = delegate
    window.center()
    return window
}

extension AppDelegate: NSWindowDelegate {
    // showTab and showHistory build theirs again on the next open.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow { settingsWindow = nil }
        if window === historyWindow { historyWindow = nil }
        // AppKit keeps the last key window after it closed, and with it the views.
        DispatchQueue.main.async { window.contentViewController = nil }
    }
}

extension AppDelegate {
    @objc func showSettings() { showTab("general") }

    @objc func showAbout() { showTab("about_tab") }

    func showTab(_ tab: String) {
        if settingsWindow == nil { settingsWindow = makeSettingsWindow() }
        settingsWindow.map { select(tab, in: $0) }
        settingsWindow?.openInFront()
    }

    func select(_ tab: String, in window: NSWindow) {
        guard let tabs = window.contentViewController as? NSTabViewController else { return }
        tabs.selectedTabViewItemIndex = tabs.tabView.indexOfTabViewItem(withIdentifier: tab)
    }

    /// The tabs and the history window were named in the old language. The window takes its title from a tab as it opens.
    func renameTabs() {
        historyWindow?.title = tr("history")
        guard let tabs = settingsWindow?.contentViewController as? NSTabViewController else { return }
        for item in tabs.tabViewItems {
            item.label = tr(item.identifier as? String ?? "")
            item.viewController?.title = item.label
        }
        settingsWindow?.title = tabs.tabViewItems[tabs.selectedTabViewItemIndex].label
    }
}

/// A setting for a control, stored like a pick in the menu.
func setting<Value>(_ key: String) -> Binding<Value> {
    Binding(
        get: { delegate.defaults.object(forKey: key) as? Value ?? AppDelegate.settings[key] as! Value },
        set: { delegate.pick([key: $0]) })
}

/// AppKit's switch at System Settings' size. SwiftUI's, beside other views in a row, ignores VoiceOver's press.
struct Switch: NSViewRepresentable {
    let label: String
    @Binding var isOn: Bool

    func makeNSView(context: Context) -> NSSwitch {
        let view = NSSwitch()
        view.target = context.coordinator
        view.action = #selector(Coordinator.flip)
        return view
    }

    func updateNSView(_ view: NSSwitch, context: Context) {
        context.coordinator.isOn = $isOn
        view.controlSize = .mini
        view.state = isOn ? .on : .off
        view.isEnabled = context.environment.isEnabled
        view.setAccessibilityLabel(label)
    }

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }
        @objc func flip(_ sender: NSSwitch) { isOn.wrappedValue = sender.state == .on }
    }
}

/// Drawn again whenever a setting changes, here or in the menu, so it shows it in the language picked.
struct Redrawn<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var changes = 0

    var body: some View {
        let _ = changes
        content().onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in changes += 1 }
    }
}

struct GeneralSettings: View {
    var body: some View {
        Redrawn {
            Form {
                Section(tr("app")) {
                    // Each language is named in itself, so it can always be found.
                    Picker(tr("language"), selection: Binding(get: { Language.current }, set: { delegate.chooseLanguage($0) })) {
                        ForEach(Language.allCases, id: \.self) { Text("\($0.flag) \($0.name)").tag($0) }
                    }
                    if delegate.claudeInstalled { Toggle(tr("only"), isOn: setting("onlyWhileClaude")) }
                    Picker(tr("every"), selection: setting("interval") as Binding<Int>) {
                        ForEach([60, 180, 300, 600], id: \.self) { Text(plural("minutes", $0 / 60)).tag($0) }
                    }
                    Toggle(isOn: Binding(get: { sendsUsageData() }, set: { setUsageData($0) })) {
                        Text(tr("usage_data"))
                        Text(tr("usage_data_note"))
                    }
                }
                // Each profile is a Claude Code folder with its own login. The ones switched on fill the bar, one after another.
                Section {
                    let all = delegate.allProfiles, on = delegate.shown
                    // A row is drawn again only when its item changes, so the item holds the names it shows.
                    let rows = all.map {
                        (
                            path: $0, name: profileName($0),
                            email: delegate.defaults.dictionary(forKey: "names")?[$0] as? String ?? folderName($0)
                        )
                    }
                    ForEach(rows, id: \.path) { path, name, email in
                        HStack {
                            // The bar always shows one, so the last one on stays on.
                            Switch(
                                label: name,
                                isOn: Binding(
                                    get: { on.contains(path) },
                                    set: { isOn in
                                        delegate.pick(["shownProfiles": all.filter { $0 == path ? isOn : on.contains($0) }])
                                    })
                            )
                            .disabled(on == [path])
                            VStack(alignment: .leading) {
                                Text(name == email ? email : "\(name) (\(email))")
                                // The Claude Code folder it is linked to.
                                Text(path.isEmpty ? "~/.claude" : (path as NSString).abbreviatingWithTildeInPath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            // After the action, so the window redraws once the alert is gone.
                            Button(tr("rename"), systemImage: "pencil") { Task { delegate.renameProfile(path) } }
                            Button(tr("link_folder"), systemImage: "folder") { Task { delegate.linkFolder(path) } }
                            Button(tr("remove"), systemImage: "trash") { Task { delegate.removeProfile(path) } }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                } header: {
                    HStack {
                        Text(tr("profile"))
                        Spacer()
                        Button(tr("add_profile")) { delegate.addProfile() }
                    }
                }
                Section(tr("notify")) {
                    Toggle(tr("notify_reached"), isOn: setting(NoticeKind.reached.setting))
                    Toggle(tr("notify_reset"), isOn: setting(NoticeKind.reset.setting))
                    Toggle(tr("notify_marks"), isOn: setting(NoticeKind.week.setting))
                    Picker(selection: setting(NoticeKind.smart.setting) as Binding<String>) {
                        Text(tr("off")).tag("off")
                        ForEach(Sensitivity.allCases, id: \.self) { Text(tr("smart_\($0.rawValue)")).tag($0.rawValue) }
                    } label: {
                        Text(tr("smart_alerts"))
                        Text(tr("smart_info"))
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

struct MenuBarSettings: View {
    let appIcon: NSImage = {
        let icon = NSApp.applicationIconImage.copy() as? NSImage ?? NSImage()
        icon.size = NSSize(width: 16, height: 16)  // the star's size
        return icon
    }()

    var body: some View {
        Redrawn {
            // Text only has no icon, Icon only no text.
            let mode = delegate.defaults.string(forKey: "menuBar")
            Form {
                Section(tr("view")) {
                    // "numbers" stays the stored value from before the label became Text only.
                    Picker(tr("display"), selection: setting("menuBar") as Binding<String>) {
                        Text(tr("both")).tag("both")
                        Text(tr("icon_only")).tag("icon")
                        Text(tr("text_only")).tag("numbers")
                    }
                    // Each choice with the icon it puts in the menu bar.
                    Picker(tr("icon"), selection: setting("icon") as Binding<String>) {
                        Label {
                            Text(tr("app_icon"))
                        } icon: {
                            Image(nsImage: appIcon)
                        }.tag("app")
                        Label {
                            Text(tr("star_icon"))
                        } icon: {
                            Image(nsImage: star(nil))
                        }.tag("star")
                    }
                    .disabled(mode == "numbers")
                    // The text on two lines.
                    Toggle(tr("compact_text"), isOn: setting("compactText")).disabled(mode == "icon")
                    // A soft rounded background behind the icon and text.
                    Toggle(tr("background"), isOn: setting("background"))
                }
                // What the menu bar shows after S and W. speedColors is the unit of P and B, which W's color compares.
                Section(tr("data")) {
                    Toggle(tr("profile_name"), isOn: setting("showProfile"))
                    Toggle(tr("resets_in"), isOn: setting("showResets"))
                    Toggle(tr("pace"), isOn: setting("showPace"))
                    Toggle(tr("budget"), isOn: setting("showBudget"))
                    // The menu's Pace and Budget lines and W's color use it too, so it stays on with both hidden.
                    Picker(tr("pace_budget"), selection: setting("speedColors") as Binding<String>) {
                        Text(tr("budget_day")).tag("day")
                        Text(tr("budget_hour")).tag("hour")
                    }
                    // Hours a day spent using Claude, so the pace ignores the rest of the day.
                    Picker(tr("work"), selection: setting("workHours") as Binding<Int>) {
                        ForEach([24, 16, 12, 8, 6, 4], id: \.self) { Text(plural("hours", $0)).tag($0) }
                    }
                }
                // They pulse while tokens are being spent.
                Section(tr("loading")) {
                    Toggle(tr("loading_icon"), isOn: setting("loadingIcon")).disabled(mode == "numbers")
                    Toggle(tr("loading_text"), isOn: setting("loadingText")).disabled(mode == "icon")
                }
            }
            .formStyle(.grouped)
        }
    }
}

extension NSWindow {
    /// macOS can refuse to activate a menu bar app while another app is in use, and then leaves its window behind that
    /// app's. Ordered front regardless, it is seen anyway.
    func openInFront() {
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}
