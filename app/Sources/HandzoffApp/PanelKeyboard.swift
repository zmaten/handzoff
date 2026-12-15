import AppKit
import Carbon.HIToolbox
import Combine
import HandzoffCore
import SwiftUI

/// What a key press means to the panel.
enum PanelKey: Equatable {
    case move(NavDirection)
    /// Return, Enter or Space: run what the cursor is on.
    case activate
    case escape
    /// "/": put the keyboard in the search field.
    case search
    /// Command-1…4: switch to that tab.
    case tab(Int)
    /// A character typed outside the search field. The keyboard has already
    /// moved it into the field, where the character lands; the view only
    /// leaves the tab bar and the list.
    case type
}

/// Carries key presses from the panel window to `PanelView`, which owns the
/// cursor. Keys are read by a local event monitor rather than SwiftUI focus:
/// rows are not focusable views, and the list must react while nothing in the
/// window is first responder.
@MainActor
final class PanelKeyboard {
    let keys = PassthroughSubject<PanelKey, Never>()
    /// Escape with nothing left to clear: hide the panel.
    var onClose: () -> Void = {}
    /// The panel the keys belong to; presses in sheets and popovers pass by.
    weak var panel: NSPanel?
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        // local monitors run on the main thread; an NSEvent may not cross the
        // isolation boundary, so only its fields do
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let window = event.window.map(ObjectIdentifier.init)
            let code = Int(event.keyCode)
            let characters = event.charactersIgnoringModifiers ?? ""
            let typed = event.characters ?? ""
            let modifiers = event.modifierFlags.rawValue
            let taken = MainActor.assumeIsolated {
                self?.take(window: window, code: code, characters: characters, typed: typed,
                           modifiers: NSEvent.ModifierFlags(rawValue: modifiers)) ?? false
            }
            return taken ? nil : event
        }
    }

    /// True when the press was the panel's and has been sent on.
    private func take(window: ObjectIdentifier?, code: Int, characters: String, typed: String,
                      modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let panel, window == ObjectIdentifier(panel), panel.attachedSheet == nil else { return false }
        let editor = panel.firstResponder as? NSTextView
        // never take keys from an input method that is composing a character
        if editor?.hasMarkedText() == true { return false }
        guard let key = Self.key(code: code, characters: characters, typed: typed, modifiers: modifiers,
                                 editing: editor != nil) else { return false }
        if key == .type {
            // the press goes on to the search field, now first responder,
            // and lands after what the field already holds
            guard let field = Self.searchField(in: panel.contentView), panel.makeFirstResponder(field),
                  let editor = panel.firstResponder as? NSTextView else { return false }
            editor.moveToEndOfDocument(nil)
            keys.send(key)
            return false
        }
        keys.send(key)
        return true
    }

    /// The panel's search field: its only editable text field.
    private static func searchField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        for child in view.subviews {
            if let field = searchField(in: child) { return field }
        }
        return nil
    }

    /// Takes the keyboard out of the search field, so arrows and Return reach
    /// the list again.
    func endEditing() {
        panel?.makeFirstResponder(nil)
    }

    /// `editing`: the search field has the keyboard. It keeps everything it
    /// needs for typing; only the keys that leave it are taken.
    /// `typed`: the characters with Shift applied, for `.type`.
    static func key(code: Int, characters: String, typed: String = "", modifiers: NSEvent.ModifierFlags,
                    editing: Bool) -> PanelKey? {
        let held = modifiers.intersection([.command, .control, .option, .shift])
        if held == .command, let digit = Int(characters), (1...4).contains(digit) {
            return .tab(digit - 1)
        }
        // Shift only capitalises: a typed character starts a search
        if held == .shift, !editing, isPrintable(typed) { return .type }
        guard held.isEmpty else { return nil }
        switch code {
        case kVK_DownArrow: return .move(.down)
        case kVK_Escape: return .escape
        default: break
        }
        guard !editing else { return nil }
        switch code {
        case kVK_UpArrow: return .move(.up)
        case kVK_LeftArrow: return .move(.left)
        case kVK_RightArrow: return .move(.right)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space: return .activate
        default:
            if characters == "/" { return .search }
            return isPrintable(typed) ? .type : nil
        }
    }

    /// Text a key types: no control characters, no function keys (AppKit
    /// reports those in the private use area).
    private static func isPrintable(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0) && !(0xE000...0xF8FF).contains($0.value)
        }
    }
}

/// The system-wide shortcut that shows the panel. Carbon hot keys need no
/// Accessibility permission, unlike a global event monitor.
@MainActor
final class GlobalHotKey {
    static let shared = GlobalHotKey()
    var onPress: () -> Void = {}
    private var reference: EventHotKeyRef?
    private var registered: GlobalShortcut = .off
    private var handlerInstalled = false

    private init() {}

    /// Registers `shortcut` in place of the current one. False when the system
    /// refuses it.
    @discardableResult
    func register(_ shortcut: GlobalShortcut) -> Bool {
        guard shortcut != registered || reference == nil else { return true }
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        registered = shortcut
        guard let modifiers = shortcut.carbonModifiers else { return true }
        installHandler()
        // 'HZOF'
        let id = EventHotKeyID(signature: 0x485A_4F46, id: 1)
        let status = RegisterEventHotKey(GlobalShortcut.keyCode, modifiers, id,
                                         GetApplicationEventTarget(), 0, &reference)
        return status == noErr
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        // Carbon delivers hot keys on the main thread
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { GlobalHotKey.shared.onPress() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// An invisible AppKit view behind a control, so a menu opened from the
/// keyboard can appear at that control instead of at the pointer.
final class MenuAnchorBox {
    weak var view: NSView?
}

struct MenuAnchor: NSViewRepresentable {
    let box: MenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}

/// The cursor's look on a row or header: an accent wash with a thin ring.
/// Always in the tree; only its opacity changes.
struct CursorHighlight: View {
    let shown: Bool
    var cornerRadius: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color.accentColor.opacity(shown ? 0.16 : 0))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Color.accentColor.opacity(shown ? 0.65 : 0), lineWidth: 1))
            .allowsHitTesting(false)
    }
}
