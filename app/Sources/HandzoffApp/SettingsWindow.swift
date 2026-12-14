import Cocoa
import SwiftUI

/// The Settings window: a regular titled window, so it stays open beside
/// the board, survives the panel closing, and remembers where it was put.
/// One window, reused; it asks before closing with unsaved changes.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()

    private var window: NSWindow?
    private var model: SettingsModel?

    func show(store: Store, pane: SettingsPane? = nil) {
        if let window, let model {
            model.reloadIfClean()
            if let pane { model.pane = pane }
            bringToFront(window)
            return
        }
        let model = SettingsModel(store: store)
        if let pane { model.pane = pane }
        let window = Self.makeWindow(model: model)
        window.isReleasedWhenClosed = false
        window.delegate = self
        // an accessory app's windows stay behind other apps' unless they ask
        window.collectionBehavior.insert(.moveToActiveSpace)
        if !window.setFrameUsingName("HandzoffSettings") { window.center() }
        window.setFrameAutosaveName("HandzoffSettings")
        self.window = window
        self.model = model
        bringToFront(window)
        // a new window focuses its first text field; opening Settings should
        // not put the caret in "Workspace root"
        DispatchQueue.main.async { window.makeFirstResponder(nil) }
    }

    /// The window and its content; the autotest snapshot renders the same.
    static func makeWindow(model: SettingsModel) -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(model: model))
        // the pane's title and the Revert/Save buttons go to the window's
        // toolbar, as in System Settings
        if #available(macOS 14.0, *) { hosting.sceneBridgingOptions = [.title, .toolbars] }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Handzoff Settings"
        window.toolbarStyle = .unified
        // before the macOS 26 toolbar, a solid grey band sat over the form;
        // with it, the toolbar is glass and content scrolling under it blurs
        if #unavailable(macOS 26.0) { window.titlebarAppearsTransparent = true }
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 760, height: 560))
        window.contentMinSize = NSSize(width: 700, height: 480)
        return window
    }

    private func bringToFront(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let model, model.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to Settings?"
        alert.informativeText = "Your changes are lost if you close without saving."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        alert.beginSheetModal(for: sender) { [weak self] response in
            MainActor.assumeIsolated {
                switch response {
                case .alertFirstButtonReturn:
                    model.save()
                    self?.close()
                case .alertThirdButtonReturn:
                    model.revert()
                    self?.close()
                default: break
                }
            }
        }
        return false
    }

    private func close() {
        window?.delegate = nil
        window?.close()
        window?.delegate = self
    }
}
