import AppKit
import SwiftUI
import HandzoffCore

/// A tooltip that can draw colour: the labels of a pull request, each with
/// its dot, in a window of its own beside the pointer. A native tooltip is
/// plain text. The bubble lives outside the panel's view tree, so a row never
/// gains or loses a view when it shows (views inserted into rows during
/// layout crashed AttributeGraph).
@MainActor
final class LabelBubble {
    static let shared = LabelBubble()

    private var window: NSPanel?
    private var pending: DispatchWorkItem?
    /// Whose labels are shown or about to be, so a late hide from one row
    /// does not close the bubble another row just opened.
    private var owner: String?

    /// Shows the labels next to the pointer after the delay a tooltip has.
    func show(_ labels: [PullRequestLabel], owner: String) {
        pending?.cancel()
        // another row's labels must not linger while this row's wait
        if self.owner != owner { window?.orderOut(nil) }
        self.owner = owner
        guard !labels.isEmpty else { return hide(owner: owner) }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.present(labels) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func hide(owner: String) {
        guard self.owner == owner else { return }
        pending?.cancel()
        pending = nil
        self.owner = nil
        window?.orderOut(nil)
        stopWatching()
    }

    /// Scrolling or resizing the panel moves the rows under a still
    /// pointer, and the bubble would then sit over the wrong one.
    private var scrollMonitor: Any?
    private var resizeObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?

    private func startWatching() {
        if scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.hideAll()
                return event
            }
        }
        if resizeObserver == nil {
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: nil, queue: .main
            ) { [weak self] note in
                let resized = ObjectIdentifier(note.object as AnyObject)
                MainActor.assumeIsolated {
                    guard let self, resized != self.window.map(ObjectIdentifier.init) else { return }
                    self.hideAll()
                }
            }
        }
    }

    private func watchResign() {
        guard resignObserver == nil else { return }
        // ⌘-Tab raises no click, so the panel's click monitor never sees it
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAll() }
        }
    }

    private func stopWatching() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    /// The panel closed: no row is under the pointer any more.
    func hideAll() {
        if let owner { hide(owner: owner) }
    }

    private func present(_ labels: [PullRequestLabel]) {
        let panel = window ?? makeWindow()
        window = panel
        let host = NSHostingView(rootView: LabelBubbleView(labels: labels))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        // below and right of the pointer, like a tooltip; kept on the screen
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x + 8, y: mouse.y - size.height - 18)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            let bounds = screen.visibleFrame
            origin.x = min(max(origin.x, bounds.minX + 4), bounds.maxX - size.width - 4)
            if origin.y < bounds.minY + 4 { origin.y = mouse.y + 12 }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
        startWatching()
        watchResign()
    }

    private func makeWindow() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        // above the panel, which sits at the status bar level
        panel.level = .popUpMenu
        // not on every Space: switching Space or app leaves the panel
        // behind without a click, and the bubble must stay with it
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        return panel
    }
}

/// The bubble's content: one line per label, its dot then its name.
private struct LabelBubbleView: View {
    let labels: [PullRequestLabel]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                HStack(spacing: 5) {
                    Circle()
                        .fill(label.rgb.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? .secondary)
                        .frame(width: 8, height: 8)
                    Text(label.name)
                        .font(.caption)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.primary.opacity(0.15), lineWidth: 1)
        )
        .fixedSize()
    }
}
