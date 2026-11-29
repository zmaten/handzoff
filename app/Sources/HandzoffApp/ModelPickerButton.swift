import AppKit
import SwiftUI
import HandzoffCore

/// Presents the searchable model picker as a transient popover anchored to the
/// footer button. A popover (rather than a modal NSMenu) is used because a
/// modal menu cannot reliably give a hosted text field keyboard focus.
@MainActor
final class ModelPickerPresenter {
    static let shared = ModelPickerPresenter()

    private var popover: NSPopover?

    private init() {}

    func present(from anchor: NSView,
                 available: [String],
                 recent: [String],
                 current: String,
                 names: [String: String] = [:],
                 onSelect: @escaping (String) -> Void) {
        dismiss()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 380, height: 340)
        let rootView = ModelPickerView(
            available: available,
            recent: recent,
            current: current,
            names: names,
            onSelect: { model in
                onSelect(model)
                ModelPickerPresenter.shared.dismiss()
            }
        )
        popover.contentViewController = NSHostingController(rootView: rootView)
        // The anchor sits inside a flipped NSHostingView, so edges are inverted
        // relative to AppKit's default: .maxY is the visual bottom, which drops
        // the popover below the button into the desktop space under the panel.
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        self.popover = popover
    }

    func dismiss() {
        popover?.close()
        popover = nil
    }
}

/// Footer control showing the current model. An AppKit button is used so the
/// popover can be anchored to the control that opened it.
struct ModelPickerButton: NSViewRepresentable {
    let title: String
    /// Friendly name from the OpenCode service, when it knows this model.
    var name: String? = nil
    let onPresent: (NSView) -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.setButtonType(.momentaryPushIn)
        button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        // middle truncation keeps both the provider and the model distinguishable
        button.lineBreakMode = .byTruncatingMiddle
        if let image = NSImage(systemSymbolName: "chevron.up.chevron.down",
                               accessibilityDescription: nil) {
            button.image = image
            button.imagePosition = .imageTrailing
        }
        button.widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        button.target = context.coordinator
        button.action = #selector(Coordinator.activate(_:))
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        nsView.title = name ?? ModelPickerModel.displayName(title)
        nsView.toolTip = "Model for new agent runs: \(title)"
        context.coordinator.onPresent = onPresent
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPresent: onPresent)
    }

    final class Coordinator: NSObject {
        var onPresent: (NSView) -> Void

        init(onPresent: @escaping (NSView) -> Void) {
            self.onPresent = onPresent
        }

        @objc func activate(_ sender: NSButton) {
            onPresent(sender)
        }
    }
}
