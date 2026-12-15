import Cocoa
import HandzoffCore
import Combine
import SwiftUI

// AppKit shell: MenuBarExtra's hosting view crashes on macOS 26
// (AttributeGraph precondition during layout), so drive an NSStatusItem directly.

/// A borderless NSPanel returns `canBecomeKey == false` by default, which
/// prevents any text input (the search field). Allow key status so controls
/// hosted in the panel can take focus and receive keystrokes.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = Store()
    private let notifier = Notifier.shared
    var statusItem: NSStatusItem?
    var panel: NSPanel?
    var clickMonitor: Any?
    /// Key presses in the panel: arrows, Return, Escape.
    private let keyboard = PanelKeyboard()
    /// The app that had the keyboard before the panel took it, so closing
    /// the panel from the keyboard can hand it back.
    private var previousApp: NSRunningApplication?
    private var shortcutObserver: NSObjectProtocol?
    /// Top edge of the panel, held constant when the window grows downward.
    private var panelTopY: CGFloat = 0
    /// Last content-derived height we applied. Auto-fit only reacts when this
    /// changes, so it never fights a manual resize.
    private var lastContentHeight: CGFloat = 0
    /// True while the user is dragging a window edge.
    private var isLiveResizing = false
    private var autotestRounds = 0
    /// Autotest only: the panel's root view, rendered to a PNG at the end of a
    /// run so visual changes can be reviewed without a visible window.
    private var snapshotSource: AnyView?
    private var cancellable: AnyCancellable?
    private var snapshotCancellable: AnyCancellable?

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where !RaycastBridge.handle(url, store: store) {
            if url.host == "open", panel?.isVisible != true { togglePanel() }
            // the right-click menu, for a live look (`screencapture`) without a click
            if url.host == "menu" { DispatchQueue.main.async { self.popUpStatusMenu() } }
            if url.host == "settings" {
                // handzoff://settings?pane=testing opens one pane
                let pane = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == "pane" }?.value.flatMap(SettingsPane.init(rawValue:))
                hidePanel()
                SettingsWindow.shared.show(store: store, pane: pane)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--version") {
            print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "dev")
            exit(0)
        }
        // the right-click menu as text: title, [x] ticked, (off) disabled
        if CommandLine.arguments.contains("--status-menu") {
            store.refreshLocal()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                for item in self.makeStatusMenu().items {
                    print(item.isSeparatorItem ? "—" : (item.state == .on || item.representedObject as? Bool == true ? "[x] " : "")
                          + item.title + (item.isEnabled ? "" : " (off)"))
                }
                exit(0)
            }
            return
        }
        if CommandLine.arguments.contains("--config-check") {
            let c = store.config
            print("site=\(c.site) email=\(c.email) token=\(c.token.isEmpty ? "MISSING" : "set")")
            print("jql=\(c.jql)")
            print("stateDir=\(c.stateDir)")
            print("config=\(AppPaths.configFile)")
            print("cli=\(AppPaths.script)")
            print("valid=\(c.isValid)")
            print("workspaceRoot=\(store.workspaceRoot)")
            print("contextDir=\(store.contextDir)")
            for project in c.repoMap.keys.sorted() {
                print("repos(\(project))=\(c.repos(for: project + "-0"))")
            }
            let agents = AgentsFile.load(from: c.stateDir)
            let classified = AgentsFile.classify(entries: agents.entries)
            print("agents=\(agents.entries)")
            print("live=\(classified.live.sorted()) failed=\(classified.failed.sorted())")
            exit(0)
        }

        // Renders every status-item state on light and dark menu bars:
        //   Handzoff --menubar-preview /tmp/menubar.png
        if let i = CommandLine.arguments.firstIndex(of: "--menubar-preview") {
            let out = CommandLine.arguments.indices.contains(i + 1)
                ? CommandLine.arguments[i + 1] : NSTemporaryDirectory() + "menubar.png"
            Self.writeMenubarPreview(to: out)
            print("menubar preview \(out)")
            exit(0)
        }
        if CommandLine.arguments.contains("--offline-check") {
            Task { @MainActor in
                await store.refreshJira()
                for result in store.sectionResults {
                    print("\(result.section.name): \(result.tickets.count) cached=\(result.cachedAt != nil) error=\(result.error ?? "-")")
                }
                print("offline=\(store.isOffline)")
                exit(0)
            }
            return
        }

        store.startTimers()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.action = #selector(statusItemClicked)
        item.button?.target = self
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        updateButton()

        cancellable = store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in Task { @MainActor in self?.updateButton() } }
        // the autotest injects synthetic tickets; they must never reach the
        // real Raycast snapshot
        let autotest = ProcessInfo.processInfo.environment["HANDZOFF_AUTOTEST"] == "1"
        // HANDZOFF_DEMO=1 (or =board): a failed run among running agents;
        // =calm: neither, only tickets waiting on you
        let demoMode = ProcessInfo.processInfo.environment["HANDZOFF_DEMO"]
        let demo = demoMode != nil
        if !autotest && !demo {
            snapshotCancellable = store.objectWillChange
                .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
                .sink { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        RaycastBridge.writeSnapshot(self.store)
                    }
                }
            RaycastBridge.writeSnapshot(store)
        }

        notifier.onAnalyze = { [weak self] key in
            self?.store.startAnalyzeByKey(key)
        }
        notifier.onFinish = { [weak self] key in
            self?.store.finishByKey(key)
        }
        notifier.onPullRequest = { [weak self] key in
            guard let store = self?.store else { return }
            store.openPullRequests(Ticket(key: key, summary: "", status: ""))
        }
        notifier.onOpenPage = { [weak self] address in
            self?.store.openWebPage(address)
        }
        notifier.onShowReview = { [weak self] key in
            guard let self, ReviewKey.isReview(key) else { return }
            self.store.requestedFindings = key
            if self.panel?.isVisible != true { self.showPanel(fromKeyboard: false) }
            NSApp.activate(ignoringOtherApps: true)
        }
        notifier.activate()

        store.onOpenSettings = { [weak self] in self?.openSettings() }
        keyboard.onClose = { [weak self] in self?.hidePanel(restoreFocus: true) }
        keyboard.start()
        // the harness and the demo run beside the installed app: they must
        // not take its shortcut
        if !autotest && !demo {
            GlobalHotKey.shared.onPress = { [weak self] in self?.hotKeyPressed() }
            registerShortcut()
            shortcutObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.registerShortcut() }
            }
        }

        LoginItem.adoptOnFirstLaunch()
        if autotest { startAutotest() }
        if demo { startDemo(calm: demoMode == "calm") }
    }

    /// README screenshots: opens the panel on a made-up board, renders it to
    /// HANDZOFF_SNAPSHOT and exits. Driven by app/screenshots.sh.
    private func startDemo(calm: Bool) {
        if ProcessInfo.processInfo.environment["HANDZOFF_DEMO"] == "story" { return startDemoStory() }
        if Store.liveDemo { return startLiveDemo() }
        store.demoInject(calm: calm)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.store.demoInject(calm: calm)
            self?.togglePanel()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            // a refresh may have run meanwhile; put the demo board back
            self?.store.demoInject(calm: calm)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self?.writeSnapshot()
                self?.writeStatusItemSnapshot()
                exit(0)
            }
        }
    }

    /// `handzoff demo` (`HANDZOFF_DEMO=live`): the panel opens on the first
    /// step of the story and stays; `DemoBanner` moves it on.
    private func startLiveDemo() {
        store.demoStory(step: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.togglePanel()
            // HANDZOFF_SNAPSHOT: what the demo looks like at one step, then exit
            guard let path = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT"] else { return }
            let step = Int(ProcessInfo.processInfo.environment["HANDZOFF_DEMO_STEP"] ?? "") ?? 0
            DemoBanner.step = step
            self?.store.demoStory(step: step)
            self?.togglePanel()
            self?.togglePanel()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self?.writeSnapshot(to: path)
                self?.writeSheetSnapshot()
                exit(0)
            }
        }
    }

    /// README demo (`HANDZOFF_DEMO=story`): one ticket walked from new to
    /// merged. Every step leaves the panel, the status item and its caption in
    /// HANDZOFF_SNAPSHOT_DIR as `NN.png`, `NN-item.png` and `NN.txt`. Driven
    /// by app/demo.sh.
    private func startDemoStory() {
        guard let directory = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_DIR"] else {
            print("HANDZOFF_DEMO=story needs HANDZOFF_SNAPSHOT_DIR")
            exit(2)
        }
        store.demoStory(step: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.store.demoStory(step: 0)
            self?.togglePanel()
            self?.renderDemoStory(step: 0, into: directory)
        }
    }

    private func renderDemoStory(step: Int, into directory: String) {
        guard step < Store.demoStoryCaptions.count else { exit(0) }
        store.demoStory(step: step)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            // a refresh may have run meanwhile; put the step back
            self.store.demoStory(step: step)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let name = directory + "/" + String(format: "%02d", step)
                self.writeSnapshot(to: name + ".png")
                self.writeStatusItemSnapshot(to: name + "-item.png")
                try? Store.demoStoryCaptions[step].write(toFile: name + ".txt", atomically: true, encoding: .utf8)
                self.renderDemoStory(step: step + 1, into: directory)
            }
        }
    }

    /// Headless reproduction harness: opens the panel and churns ticket state
    /// exactly like a fetch completion would. Exits 0 after surviving 30 updates.
    private func startAutotest() {
        print("AUTOTEST start")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            print("AUTOTEST showing panel")
            self?.togglePanel()
        }
        autotestRounds = 0
        // a scheduled timer fires on the main run loop
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.autotestRounds += 1
                print("AUTOTEST round \(self.autotestRounds)")
                self.store.testInject(round: self.autotestRounds)
                // walk the cursor while the rows churn under it; nothing is
                // ever activated, so no agent starts
                let walk: [PanelKey] = [.move(.down), .move(.down), .move(.right), .move(.right),
                                        .move(.left), .move(.down), .move(.up), .move(.left)]
                self.keyboard.keys.send(walk[self.autotestRounds % walk.count])
                guard self.autotestRounds >= 30 else { return }
                self.writeSnapshot()
                self.writeSheetSnapshot()
                self.writeSettingsSnapshot()
                print("AUTOTEST PASSED")
                exit(0)
            }
        }
    }

    /// Demo only: the status item as it looks for the current board (full
    /// glow, dark menu bar), 4x, transparent, to HANDZOFF_SNAPSHOT_MENUBAR.
    private func writeStatusItemSnapshot(to explicit: String? = nil) {
        guard let path = explicit ?? ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_MENUBAR"],
              let s = menubarState else { return }
        let scale: CGFloat = 4
        var rep: NSBitmapImageRep?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            Self.imageCache = nil
            let image = Self.menubarImage(count: s.count, working: s.working, failed: s.failed,
                                          attention: s.attention, glow: false, pulse: 1)
            let r = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: Int(image.size.width * scale),
                                     pixelsHigh: Int(image.size.height * scale),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
            r.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            Self.imageCache = nil
            rep = r
        }
        try? rep?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Autotest only: the review sheet of one synthetic ticket, rendered to
    /// HANDZOFF_SNAPSHOT_SHEET, so its pull request section can be looked at
    /// without clicking through the app. HANDZOFF_SNAPSHOT_SHEET_KEY picks the
    /// ticket; a review key ("rv_acme_api-13") picks an agent review's
    /// findings instead.
    private func writeSheetSnapshot() {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["HANDZOFF_SNAPSHOT_SHEET"] else { return }
        let key = environment["HANDZOFF_SNAPSHOT_SHEET_KEY"] ?? "TST-PR-BLOCKED"
        let ticket = store.tickets.first { $0.key == key } ?? Ticket(key: key, summary: "", status: "")
        let content = ReviewKey.isReview(key)
            ? AnyView(FindingsSheetView(key: key)) : AnyView(SummarySheetView(ticket: ticket))
        let sheet = content
            .environmentObject(store)
            .background(Color(nsColor: .windowBackgroundColor))
        let hosting = NSHostingView(rootView: sheet)
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("AUTOTEST sheet snapshot \(path)")
    }

    /// Autotest only: the Settings window rendered to HANDZOFF_SNAPSHOT_SETTINGS,
    /// one PNG per pane (`<name>-<pane>.png`), or only
    /// HANDZOFF_SNAPSHOT_SETTINGS_PANE.
    private func writeSettingsSnapshot() {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["HANDZOFF_SNAPSHOT_SETTINGS"] else { return }
        let only = environment["HANDZOFF_SNAPSHOT_SETTINGS_PANE"].flatMap(SettingsPane.init(rawValue:))
        let base = (path as NSString).deletingPathExtension
        for pane in only.map({ [$0] }) ?? SettingsPane.allCases {
            let model = SettingsModel(store: store)
            model.pane = pane
            let window = SettingsWindow.makeWindow(model: model)
            window.appearance = NSAppearance(named: .darkAqua)
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            window.orderFront(nil)
            // let the toolbar and the split view settle before drawing
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            // the frame view draws the titlebar and toolbar too
            guard let frame = window.contentView?.superview,
                  let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { continue }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            let out = "\(base)-\(pane.rawValue).png"
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            window.orderOut(nil)
            print("AUTOTEST settings snapshot \(out)")
        }
    }

    /// Autotest only: render the panel content to a PNG so a run leaves a
    /// reviewable image even when no window can stay on screen. Uses a real
    /// hosting view off screen because ImageRenderer cannot draw AppKit-backed
    /// controls.
    private func writeSnapshot(to explicit: String? = nil) {
        guard let source = snapshotSource else { return }
        // the panel opacity setting (screenshots.sh passes -panelOpacity) over
        // a transparent backdrop; frame.swift draws the glass behind it
        let hosting = NSHostingView(rootView: source.modifier(PanelBackdrop()))
        let height = min(max(hosting.fittingSize.height, 300), 2400)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: height))
        container.appearance = NSAppearance(named: .darkAqua)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.frame = container.bounds
        container.addSubview(hosting)
        let window = NSWindow(contentRect: container.frame,
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = container
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        container.layoutSubtreeIfNeeded()
        guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return }
        container.cacheDisplay(in: container.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let path = explicit ?? ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT"]
            ?? NSTemporaryDirectory() + "handzoff-autotest.png"
        guard (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return }
        print("AUTOTEST snapshot \(path) \(Int(rep.size.width))x\(Int(rep.size.height))")
    }

    /// Settings stores the shortcut in UserDefaults; any change there
    /// re-registers it (a no-op when it is the same one).
    private func registerShortcut() {
        let shortcut = GlobalShortcut.stored(UserDefaults.standard.string(forKey: GlobalShortcut.key))
        if !GlobalHotKey.shared.register(shortcut) {
            FileHandle.standardError.write(Data("handzoff: could not register \(shortcut.label)\n".utf8))
        }
    }

    /// The global shortcut: shows the panel with the keyboard in it, hands
    /// the keyboard back when the panel already has it.
    private func hotKeyPressed() {
        guard let panel, panel.isVisible else {
            showPanel(fromKeyboard: true)
            return
        }
        // a sheet (a prompt being written, Settings) is never dismissed by
        // the shortcut; it only comes back to the front
        if let sheet = panel.attachedSheet {
            NSApp.activate(ignoringOtherApps: true)
            sheet.makeKeyAndOrderFront(nil)
        } else if NSApp.isActive && panel.isKeyWindow {
            hidePanel(restoreFocus: true)
        } else {
            rememberFrontApp()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func rememberFrontApp() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
    }

    /// The gear, "Add a section in Settings" and ⌘,: the panel floats above
    /// normal windows, so it closes before the Settings window comes up.
    @objc func openSettings() {
        hidePanel()
        SettingsWindow.shared.show(store: store)
    }

    /// Left click toggles the panel; right click and ⌃-click open the menu
    /// (`StatusMenu.swift`).
    @objc private func statusItemClicked() {
        if statusClickWantsMenu { showStatusMenu() } else { togglePanel() }
    }

    func togglePanel() {
        if let panel, panel.isVisible {
            hidePanel()
            return
        }
        showPanel(fromKeyboard: false)
    }

    private func showPanel(fromKeyboard: Bool) {
        guard let button = statusItem?.button, let window = button.window,
              let iconScreen = window.screen else { return }
        let placement = PanelPlacement.stored(UserDefaults.standard.string(forKey: PanelPlacement.key))
        let centered = placement.centers(fromKeyboard: fromKeyboard)
        // centred: on the screen the pointer is on, where the user is looking
        let pointer = NSEvent.mouseLocation
        let screenFrame = centered
            ? (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? iconScreen).visibleFrame
            : iconScreen.visibleFrame
        // A panel that reports !isVisible can still be on screen (e.g. after
        // the app was hidden and unhidden, or across a Space switch). Building
        // a new one on top would orphan it: a stale, unclosable window that
        // swallows clicks. Tear down every earlier panel first.
        closeAllPanels()

        let rootView = PanelView(keyboard: keyboard, startsSelected: fromKeyboard,
                                 onResizeContent: { [weak self] height in
            self?.resizePanel(toContentHeight: height + (Store.liveDemo ? DemoBanner.height : 0))
        }).modifier(DemoBannerHost()).modifier(PanelBackdrop()).environmentObject(store)
        snapshotSource = AnyView(rootView)
        let hosting = NSHostingView(rootView: rootView)
        let ideal = hosting.fittingSize
        // the first measurement can be the whole list (Archive); clamp it like
        // every later resize so the panel never outgrows the screen
        let top = PanelPlacement.top(centered: centered, icon: window.frame, screen: screenFrame)
        let available = top - screenFrame.minY
        let size = NSSize(width: max(ideal.width, 480),
                          height: min(max(ideal.height, 300), Self.maxHeight(available: available)))

        // the top edge stays put as the list grows; see resizePanel
        let x = PanelPlacement.left(centered: centered, width: size.width, icon: window.frame, screen: screenFrame)
        let rect = NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
        panelTopY = rect.maxY

        let panel = KeyablePanel(contentRect: rect,
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        // glass can only sample what is behind the window if it is not opaque
        panel.isOpaque = false
        panel.hasShadow = false
        panel.delegate = self
        // fresh baseline: let the first content measurement size this panel
        lastContentHeight = 0
        // Liquid Glass on macOS 26+, rounded masked layer before that
        panel.contentView = LiquidGlass.container(around: hosting, size: size)
        panel.initialFirstResponder = nil
        rememberFrontApp()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Opening the panel must not focus the search field; clear the field's
        // automatic first-responder status once layout has settled.
        panel.makeFirstResponder(nil)
        DispatchQueue.main.async { panel.makeFirstResponder(nil) }
        self.panel = panel
        keyboard.panel = panel

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hidePanel() }
        }
    }

    /// Grows or shrinks the panel so the ticket list needs no scrolling, keeping
    /// the top edge pinned where the panel opened and clamping to the screen.
    /// A menu bar panel stays a glanceable surface: it grows with its list
    /// up to a comfortable height and scrolls beyond that, never past the
    /// space below the menu bar.
    private static func maxHeight(available: CGFloat) -> CGFloat {
        max(300, min(available, 760))
    }

    private func resizePanel(toContentHeight desired: CGFloat) {
        guard let panel, panel.isVisible else { return }
        // never interfere with an in-progress drag
        guard !isLiveResizing else { return }
        guard let screen = panel.screen?.visibleFrame ?? statusItem?.button?.window?.screen?.visibleFrame
        else { return }

        // space available below the panel's fixed top edge
        let maxHeight = Self.maxHeight(available: panelTopY - screen.minY)
        let height = min(max(desired, 300), maxHeight)
        // only react to a change in the *content-derived* height; a manual
        // resize leaves that untouched, so the user's size sticks
        guard abs(height - lastContentHeight) > 0.5 else { return }
        lastContentHeight = height

        var frame = panel.frame
        frame.origin.y = panelTopY - height
        frame.size.height = height
        panel.setFrame(frame, display: true, animate: false)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        isLiveResizing = true
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        isLiveResizing = false
    }

    /// `restoreFocus`: the panel was closed from the keyboard, so the app
    /// that had the keyboard before gets it back. A click elsewhere already
    /// activates whatever was clicked.
    func hidePanel(restoreFocus: Bool = false) {
        panel?.orderOut(nil)
        LabelBubble.shared.hideAll()
        if let monitor = clickMonitor { NSEvent.removeMonitor(monitor) }
        clickMonitor = nil
        guard restoreFocus, NSApp.isActive, let app = previousApp, !app.isTerminated else { return }
        if #available(macOS 14.0, *) {
            NSApp.yieldActivation(to: app)
            app.activate(from: .current, options: [])
        } else {
            app.activate(options: [])
        }
    }

    /// Closes the current panel and any earlier one still around, so only
    /// the panel `togglePanel` is about to create can ever be on screen.
    private func closeAllPanels() {
        hidePanel()
        for window in NSApp.windows where window is KeyablePanel {
            window.delegate = nil
            window.orderOut(nil)
            window.close()
        }
        panel = nil
    }

    func updateButton() {
        guard let button = statusItem?.button else { return }
        let visibleKeys = Set(store.visibleTickets.map(\.key))
        // counted by row state, so a ticket that moved on to a pull request is
        // not still counted for the review it already had
        let states = store.visibleTickets.map { store.state(for: $0) }
        let failed = states.count { $0.tone == .error }
        let waiting = store.waitingAgents.intersection(visibleKeys).count
        let review = states.count { $0 == .needsReview || $0 == .prFeedback }
        // same grammar as the rows: the dot only ever names the tone that
        // outranks the others, never a private menubar palette
        menubarState = (store.menuCount, store.workingCount > 0, failed > 0,
                        waiting + review > 0, store.newTicketGlow)
        // only the pure running state pulses; failure and needs-you outrank it
        // running outranks every other state, so it always pulses
        let pulsing = store.workingCount > 0
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if pulsing && pulseTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.drawMenubar() }
            }
            RunLoop.main.add(timer, forMode: .common)
            pulseTimer = timer
        } else if !pulsing {
            pulseTimer?.invalidate()
            pulseTimer = nil
        }
        drawMenubar()
        button.toolTip = """
            \(store.menuCount) open · \(store.workingCount) running · \
            \(failed) failed · \(waiting) needs input · \(review) needs review
            """
    }

    private var menubarState: (count: Int, working: Bool, failed: Bool, attention: Bool, glow: Bool)?
    private var pulseTimer: Timer?

    /// One full breath of the running glow, in seconds.
    static let pulsePeriod: Double = 2.4

    private func drawMenubar() {
        guard let button = statusItem?.button, let s = menubarState else { return }
        // smooth 0…1…0 breath; steady full glow when not pulsing
        let phase = Date().timeIntervalSinceReferenceDate / Self.pulsePeriod
        let pulse = pulseTimer == nil ? 1 : CGFloat(0.5 - 0.5 * cos(2 * .pi * phase))
        button.image = Self.menubarImage(count: s.count, working: s.working, failed: s.failed,
                                         attention: s.attention, glow: s.glow, pulse: pulse)
    }

    // regenerating the image only on change keeps the status item cheap
    private static var imageCache: (key: Int, working: Bool, failed: Bool,
                                    attention: Bool, glow: Bool, pulse: Int, image: NSImage)?

    static func writeMenubarPreview(to path: String) {
        let states: [(String, Int, Bool, Bool, Bool, CGFloat)] = [
            ("quiet", 7, false, false, false, 1), ("running, glow low", 7, true, false, false, 0),
            ("running, glow high", 7, true, false, false, 1),
            ("attention", 12, false, false, true, 1), ("failed", 12, false, true, false, 1),
            ("running + failed + needs you", 12, true, true, true, 1),
        ]
        let scale: CGFloat = 4, cell: CGFloat = 70
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell * CGFloat(states.count) * scale),
                                   pixelsHigh: Int(22 * 2 * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: cell * CGFloat(states.count), height: 44)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (row, (name, bar)) in [("darkAqua", NSColor(white: 0.16, alpha: 1)),
                                   ("aqua", NSColor(white: 0.93, alpha: 1))].enumerated() {
            NSAppearance(named: NSAppearance.Name(rawValue: "NSAppearanceName" + name.prefix(1).uppercased()
                                                  + name.dropFirst()))?.performAsCurrentDrawingAppearance {
                bar.setFill(); NSRect(x: 0, y: CGFloat(row) * 22, width: cell * CGFloat(states.count), height: 22).fill()
                for (col, state) in states.enumerated() {
                    imageCache = nil
                    let image = menubarImage(count: state.1, working: state.2, failed: state.3,
                                             attention: state.4, glow: false, pulse: state.5)
                    image.draw(at: NSPoint(x: CGFloat(col) * cell + 8, y: CGFloat(row) * 22),
                               from: .zero, operation: .sourceOver, fraction: 1)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        imageCache = nil
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// The app's raised-hands artwork as a vector path (HandsGlyph is
    /// generated from Icon/handzoff-source.svg by icon-gen).
    private static let handsPath = SVGPath.cgPath(HandsGlyph.pathData,
                                                  flipHeight: CGFloat(HandsGlyph.viewBoxHeight))

    /// `pulse` (0…1) drives the running state: glow strength and the hands'
    /// blend from the menu bar colour (0) to blue (1). Other states ignore it.
    static func menubarImage(count: Int, working: Bool, failed: Bool,
                             attention: Bool, glow: Bool, pulse: CGFloat = 1) -> NSImage {
        let pulseStep = Int((pulse * 20).rounded())
        if let cached = imageCache, cached.key == count, cached.working == working,
           cached.failed == failed, cached.attention == attention, cached.glow == glow,
           cached.pulse == pulseStep {
            return cached.image
        }
        // tone of the hands: failure outranks attention, attention outranks
        // running, quiet follows the menu bar
        // the same tone colours as the rows (TicketState+UI.swift), resolved for
        // the dark panel they are seen in, so the menu bar never has its own palette
        func rowColor(_ tone: StateTone) -> NSColor {
            var color = NSColor(tone.color)
            NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
                color = NSColor(tone.color).usingColorSpace(.sRGB) ?? color
            }
            return color
        }
        // the hands show one state: running outranks failure, failure outranks
        // needs-you. Running and failed colour the hands; needs-you keeps them
        // neutral and only glows, so it reads as a nudge. A failure while
        // agents run still shows in the red count.
        let tone: NSColor? = working ? rowColor(.running) : failed ? rowColor(.error) : nil
        let glowTone: NSColor? = working ? rowColor(.running) : failed ? rowColor(.error)
            : attention ? rowColor(.attention) : nil
        let countText = NSAttributedString(
            string: "\(count)",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: failed ? .semibold : .regular),
                .foregroundColor: failed ? rowColor(.error) : NSColor.textColor,
            ]
        )
        let glyphWidth: CGFloat = 22
        let gap: CGFloat = 4
        let width = ceil(1 + glyphWidth + gap + countText.size().width + 1)
        let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            if glow {
                let halo = NSShadow()
                halo.shadowColor = NSColor.textColor.withAlphaComponent(0.9)
                halo.shadowBlurRadius = 4
                halo.shadowOffset = .zero
                halo.set()
            }
            if let hands = handsPath {
                // scale the artwork's tight bounds to the glyph width, centred
                let b = hands.boundingBoxOfPath
                let k = glyphWidth / b.width
                var t = CGAffineTransform(translationX: 1, y: (22 - b.height * k) / 2)
                    .scaledBy(x: k, y: k)
                    .translatedBy(x: -b.minX, y: -b.minY)
                if let placed = hands.copy(using: &t), let ctx = NSGraphicsContext.current?.cgContext {
                    NSGraphicsContext.saveGraphicsState()
                    if let glowTone {
                        // running and needs-you share the strong halo; running
                        // breathes between faint and full, failure stays steady
                        let strong = working || !failed
                        let breath = working ? 0.25 + 0.75 * pulse : 1
                        let shine = NSShadow()
                        shine.shadowColor = glowTone.withAlphaComponent((strong ? 0.95 : 0.55) * breath)
                        shine.shadowBlurRadius = strong ? 3.5 : 2.5
                        shine.shadowOffset = .zero
                        shine.set()
                    }
                    ctx.addPath(placed)
                    // running: the hands breathe from the menu bar colour to blue
                    // in step with the glow; other states hold their colour
                    var fill = tone ?? NSColor.textColor
                    if working, let tone,
                       let base = NSColor.textColor.usingColorSpace(.sRGB),
                       let blended = base.blended(withFraction: pulse, of: tone) {
                        fill = blended
                    }
                    ctx.setFillColor(fill.cgColor)
                    ctx.fillPath()
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            countText.draw(at: NSPoint(x: 1 + glyphWidth + gap, y: 4))
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = false
        imageCache = (count, working, failed, attention, glow, pulseStep, image)
        return image
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
// An accessory app has no menu bar of its own, but standard editing shortcuts
// (Cmd+V/C/X/A/Z) are dispatched through NSApp.mainMenu key equivalents. Without
// an Edit menu, text fields such as the custom prompt editor cannot paste.
MainActor.assumeIsolated { app.mainMenu = makeEditMenu() }
app.run()

@MainActor
func makeEditMenu() -> NSMenu {
    let main = NSMenu()
    let editItem = NSMenuItem()
    main.addItem(editItem)
    let edit = NSMenu(title: "Edit")
    // the first menu is the application menu: ⌘, opens Settings from the
    // panel and from any other Handzoff window
    let settings = edit.addItem(withTitle: "Settings…", action: #selector(AppDelegate.openSettings),
                                keyEquivalent: ",")
    settings.target = NSApp.delegate
    edit.addItem(.separator())
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    return main
}
