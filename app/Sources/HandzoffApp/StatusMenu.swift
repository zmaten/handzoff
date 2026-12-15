import Cocoa
import HandzoffCore
import ServiceManagement

// The status item's right-click (and ⌃-click) menu: Quit, and the app-wide
// things that have no row of their own in the panel.

extension Store {
    /// Agents with a live process.
    var runningAgentKeys: Set<String> { activeAgents }
    /// Agents stopped by `pause`, reviews included (`pausedAgents` holds only
    /// the board's tickets).
    var pausedAgentKeys: Set<String> {
        Set(agentStates.entries.filter { $0.value.exit == nil && ($0.value.paused ?? false) }.keys)
    }

    func pauseAllAgents() {
        for key in runningAgentKeys.subtracting(pausedAgentKeys).sorted() { runScript(["pause", key]) }
    }

    func resumeAllAgents() {
        for key in pausedAgentKeys.sorted() { runScript(["resume", key]) }
    }

    /// The panel's refresh button: local state, Jira and both forge polls.
    func refreshEverything() {
        refreshLocal()
        Task { await refreshJira() }
        syncPullRequests()
        syncPullRequestList()
    }

    /// The tickets handzoff follows, as a Jira search; nil without a site.
    var jiraSearchURL: URL? {
        guard !config.site.isEmpty else { return nil }
        guard !config.jql.isEmpty else { return URL(string: "https://\(config.site)/jira") }
        var components = URLComponents(string: "https://\(config.site)/issues/")
        components?.queryItems = [URLQueryItem(name: "jql", value: config.jql)]
        return components?.url
    }
}

/// Opens at login through `SMAppService`. `install.sh` used to add a System
/// Events login item; the app now owns it, so the menu can switch it off.
@MainActor
enum LoginItem {
    private static let adoptedKey = "loginItem.adopted"

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Only the installed app: the demo's copy and the autotest run from
    /// elsewhere and must not register themselves.
    static var applies: Bool {
        !Store.usesMadeUpData && Bundle.main.bundlePath.hasSuffix(".app")
    }

    /// First launch after an install: open at login, as `install.sh` used to
    /// arrange. Later launches respect what the user chose in the menu.
    static func adoptOnFirstLaunch() {
        guard applies, !UserDefaults.standard.bool(forKey: adoptedKey) else { return }
        UserDefaults.standard.set(true, forKey: adoptedKey)
        if !isEnabled { try? SMAppService.mainApp.register() }
    }

    static func toggle() throws {
        if isEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
    }
}

extension AppDelegate {
    static let releasesPage = "https://github.com/zmaten/handzoff/releases/latest"
    private static let latestReleaseAPI = "https://api.github.com/repos/zmaten/handzoff/releases/latest"

    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// A right click or ⌃-click on the icon opens the menu; a plain click
    /// still toggles the panel.
    var statusClickWantsMenu: Bool {
        guard let event = NSApp.currentEvent else { return false }
        return event.type == .rightMouseUp || event.type == .rightMouseDown
            || event.modifierFlags.contains(.control)
    }

    /// A right click: the menu is the item's for this one click, so the
    /// system places it under the menu bar (a menu bar with a notch is taller
    /// than the icon's button) and highlights the icon; afterwards the item
    /// has no menu again and a left click toggles the panel.
    func showStatusMenu() {
        guard let item = statusItem else { return }
        hidePanel()
        item.menu = makeStatusMenu()
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// `handzoff://menu`: without a click to track, `performClick` opens no
    /// menu, so it pops up at the icon's left edge, below the whole menu bar.
    func popUpStatusMenu() {
        guard let button = statusItem?.button, let window = button.window else { return }
        hidePanel()
        // anchored to the button (a menu popped up in no view does not open
        // from a background app), at the bottom of the menu bar in its coordinates
        let barBottom = min(window.frame.minY, window.screen?.visibleFrame.maxY ?? window.frame.minY)
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: window.frame.minX, y: barBottom - 4))
        let below = button.convert(inWindow, from: nil).y
        button.highlight(true)
        makeStatusMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: button)
        button.highlight(false)
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // one ticked item would add a checkmark column, an empty gap left of
        // every icon; Open at Login shows its state in its icon instead
        menu.showsStateColumn = false
        let demo = Store.liveDemo

        let open = add(to: menu, "Open Handzoff", #selector(menuOpenPanel), symbol: "macwindow")
        let shortcut = GlobalShortcut.stored(UserDefaults.standard.string(forKey: GlobalShortcut.key))
        if let flags = shortcut.modifierFlags {
            open.keyEquivalent = "h"
            open.keyEquivalentModifierMask = flags
        }
        let refresh = add(to: menu, "Refresh Now", #selector(menuRefresh), key: "r", symbol: "arrow.clockwise")
        refresh.isEnabled = !demo

        menu.addItem(.separator())
        let running = store.runningAgentKeys.subtracting(store.pausedAgentKeys)
        let paused = store.pausedAgentKeys
        info(in: menu, StatusMenuText.agents(running: running.count, paused: paused.count),
             symbol: running.isEmpty ? "moon.zzz" : "bolt.fill")
        if store.isOffline { info(in: menu, "Offline — showing cached tickets", symbol: "wifi.slash") }
        if let date = store.lastRefresh {
            info(in: menu, "Last refresh \(date.formatted(date: .omitted, time: .shortened))", symbol: "clock")
        }
        let pause = add(to: menu, "Pause All Agents", #selector(menuPauseAll), symbol: "pause.circle")
        pause.isEnabled = !demo && !running.isEmpty
        if !paused.isEmpty {
            let resume = add(to: menu, "Resume All Agents", #selector(menuResumeAll), symbol: "play.circle")
            resume.isEnabled = !demo
        }

        menu.addItem(.separator())
        let jira = add(to: menu, "Open Tickets in Jira", #selector(menuOpenJira), symbol: "ticket")
        jira.isEnabled = !demo && store.jiraSearchURL != nil
        add(to: menu, "Open Pull Requests on GitHub", #selector(menuOpenGitHub), symbol: "arrow.triangle.pull")
            .isEnabled = !demo
        add(to: menu, "Open State Folder", #selector(menuOpenState), symbol: "folder").isEnabled = !demo

        menu.addItem(.separator())
        add(to: menu, "Settings…", #selector(openSettings), key: ",", symbol: "gearshape").isEnabled = !demo
        let loginOn = LoginItem.isEnabled
        let login = add(to: menu, "Open at Login", #selector(menuToggleLogin),
                        symbol: loginOn ? "checkmark.circle.fill" : "circle")
        // no `state`: AppKit would still draw its checkmark beside the icon
        login.representedObject = loginOn
        login.setAccessibilityValue(loginOn ? "on" : "off")
        login.isEnabled = LoginItem.applies && !demo
        add(to: menu, "About Handzoff", #selector(menuAbout), symbol: "info.circle")
        add(to: menu, "Check for Updates…", #selector(menuCheckForUpdates), symbol: "arrow.down.circle")
            .isEnabled = !demo

        menu.addItem(.separator())
        let quit = add(to: menu, "Quit Handzoff", #selector(menuQuit), key: "q", symbol: "power")
        quit.toolTip = running.isEmpty ? nil : "Running agents keep going after Handzoff quits."
        return menu
    }

    @discardableResult
    private func add(to menu: NSMenu, _ title: String, _ action: Selector, key: String = "",
                     symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.setSymbol(symbol)
        menu.addItem(item)
        return item
    }

    private func info(in menu: NSMenu, _ title: String, symbol: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.setSymbol(symbol)
        menu.addItem(item)
    }

    @objc private func menuOpenPanel() { if panel?.isVisible != true { togglePanel() } }
    @objc private func menuRefresh() { store.refreshEverything() }
    @objc private func menuPauseAll() { store.pauseAllAgents() }
    @objc private func menuResumeAll() { store.resumeAllAgents() }
    @objc private func menuOpenJira() { if let url = store.jiraSearchURL { NSWorkspace.shared.open(url) } }
    @objc private func menuOpenGitHub() { store.openWebPage("https://github.com/pulls") }
    @objc private func menuOpenState() {
        NSWorkspace.shared.open(URL(fileURLWithPath: store.config.stateDir, isDirectory: true))
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    @objc private func menuToggleLogin() {
        do {
            try LoginItem.toggle()
        } catch {
            alert("Could not change “Open at Login”", error.localizedDescription)
        }
    }

    @objc private func menuAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: appVersion, .version: ""])
    }

    @objc private func menuCheckForUpdates() {
        guard let url = URL(string: Self.latestReleaseAPI) else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Handzoff", forHTTPHeaderField: "User-Agent")
        let current = appVersion
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            let tag = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["tag_name"]
                as? String
            Task { @MainActor in
                self?.reportUpdate(latest: tag, current: current, error: error)
            }
        }.resume()
    }

    private func reportUpdate(latest: String?, current: String, error: Error?) {
        guard let latest else {
            alert("Could not check for updates", error?.localizedDescription ?? "GitHub did not name a release.")
            return
        }
        let message: String
        let offerPage: Bool
        if ReleaseVersion.numbers(current) == nil {
            message = "This is a development build (\(current)). The latest release is \(latest)."
            offerPage = true
        } else if ReleaseVersion.isNewer(latest, than: current) {
            message = "Handzoff \(latest) is available; you have \(current)."
            offerPage = true
        } else {
            message = "You have the latest release (\(current))."
            offerPage = false
        }
        let alert = NSAlert()
        alert.messageText = offerPage ? "Handzoff \(latest)" : "Handzoff is up to date"
        alert.informativeText = message
        if offerPage {
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Later")
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, offerPage {
            store.openWebPage(Self.releasesPage)
        }
    }

    private func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

extension GlobalShortcut {
    /// The shortcut as a menu item's modifiers (the key is always H).
    var modifierFlags: NSEvent.ModifierFlags? {
        switch self {
        case .controlOption: return [.control, .option]
        case .controlShift: return [.control, .shift]
        case .controlOptionCommand: return [.control, .option, .command]
        case .hyper: return [.control, .option, .shift, .command]
        case .off: return nil
        }
    }
}
