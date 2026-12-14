import Foundation

/// One place the keyboard cursor can rest in the panel's list: a row, a
/// collapsible section header, or a fold toggle.
public struct NavStop: Equatable, Sendable {
    public let id: String
    /// Actions to the right of the stop, reached with the right arrow.
    public let actions: Int
    /// The stop has an action on its left (a row's state icon), reached with
    /// the left arrow.
    public let leading: Bool

    public init(id: String, actions: Int = 0, leading: Bool = false) {
        self.id = id
        self.actions = actions
        self.leading = leading
    }
}

/// Where the keyboard cursor is: a stop, and within it the stop itself
/// (slot 0), its leading action (-1) or one of its actions (1…n).
public struct NavCursor: Equatable, Sendable {
    public var id: String
    public var slot: Int

    public init(id: String, slot: Int = 0) {
        self.id = id
        self.slot = slot
    }
}

public enum NavDirection: Sendable {
    case up, down, left, right
}

public enum NavMove: Equatable, Sendable {
    case cursor(NavCursor)
    /// Up from the first stop: the cursor leaves the list for what sits
    /// above it (the tab bar, then the search field).
    case leave
    case stay
}

/// Arrow-key movement in the panel's list, kept apart from the views so it
/// can be tested: up and down walk the stops, left and right walk one stop's
/// actions.
public enum PanelNavigation {
    /// `cursor` is nil while the keyboard is above the list or nothing is
    /// selected yet. `lastIndex` is where the cursor last was: when its stop
    /// has left the list (a settled row), movement resumes from that position
    /// instead of jumping back to the top.
    /// On the tab bar, left and right step through the tabs and stop at the
    /// ends.
    public static func tab(_ direction: NavDirection, from index: Int, count: Int) -> Int {
        switch direction {
        case .left: return max(index - 1, 0)
        case .right: return min(index + 1, count - 1)
        case .up, .down: return index
        }
    }

    public static func move(_ direction: NavDirection, from cursor: NavCursor?,
                            in stops: [NavStop], lastIndex: Int? = nil) -> NavMove {
        guard let cursor else {
            switch direction {
            case .down: return stops.first.map { .cursor(NavCursor(id: $0.id)) } ?? .stay
            case .up: return .leave
            case .left, .right: return .stay
            }
        }
        guard let index = stops.firstIndex(where: { $0.id == cursor.id }) else {
            guard let lastIndex, !stops.isEmpty else {
                return move(direction, from: nil, in: stops)
            }
            switch direction {
            // the stop that took the vanished one's place
            case .down: return .cursor(NavCursor(id: stops[min(max(lastIndex, 0), stops.count - 1)].id))
            case .up:
                let previous = min(lastIndex, stops.count) - 1
                return previous >= 0 ? .cursor(NavCursor(id: stops[previous].id)) : .leave
            case .left, .right: return .stay
            }
        }
        let stop = stops[index]
        // the row can lose actions while the cursor sits on one: step from
        // the nearest slot it still has
        let slot = min(max(cursor.slot, stop.leading ? -1 : 0), stop.actions)
        switch direction {
        case .down:
            guard index + 1 < stops.count else { return .stay }
            return .cursor(NavCursor(id: stops[index + 1].id))
        case .up:
            guard index > 0 else { return .leave }
            return .cursor(NavCursor(id: stops[index - 1].id))
        case .right:
            guard slot < stop.actions else { return slot == cursor.slot ? .stay : .cursor(NavCursor(id: cursor.id, slot: slot)) }
            return .cursor(NavCursor(id: cursor.id, slot: slot + 1))
        case .left:
            guard slot > (stop.leading ? -1 : 0) else { return slot == cursor.slot ? .stay : .cursor(NavCursor(id: cursor.id, slot: slot)) }
            return .cursor(NavCursor(id: cursor.id, slot: slot - 1))
        }
    }
}

/// The system-wide shortcut that shows the panel: always the H key, with one
/// of a few modifier sets. Plain Command-H and Option-Command-H belong to the
/// system (Hide, Hide Others), so they are not offered.
public enum GlobalShortcut: String, CaseIterable, Identifiable, Sendable {
    case controlOption = "ctrl+opt"
    case controlShift = "ctrl+shift"
    case controlOptionCommand = "ctrl+opt+cmd"
    case hyper = "ctrl+opt+shift+cmd"
    case off

    /// UserDefaults key holding the raw value.
    public static let key = "globalShortcut"
    public static let `default` = GlobalShortcut.controlOption
    /// Virtual key code of H (`kVK_ANSI_H`): a key position, the same on
    /// every keyboard layout.
    public static let keyCode: UInt32 = 4

    public var id: String { rawValue }

    public static func stored(_ raw: String?) -> GlobalShortcut {
        raw.flatMap(GlobalShortcut.init(rawValue:)) ?? .default
    }

    public var label: String {
        switch self {
        case .controlOption: return "⌃⌥H"
        case .controlShift: return "⌃⇧H"
        case .controlOptionCommand: return "⌃⌥⌘H"
        case .hyper: return "⌃⌥⇧⌘H"
        case .off: return "Off"
        }
    }

    /// Carbon modifier mask (`cmdKey`, `shiftKey`, `optionKey`, `controlKey`);
    /// nil when the shortcut is off.
    public var carbonModifiers: UInt32? {
        let command: UInt32 = 0x0100, shift: UInt32 = 0x0200, option: UInt32 = 0x0800, control: UInt32 = 0x1000
        switch self {
        case .controlOption: return control | option
        case .controlShift: return control | shift
        case .controlOptionCommand: return control | option | command
        case .hyper: return control | option | shift | command
        case .off: return nil
        }
    }
}

/// Where the panel opens. By default it follows how it was opened: a click on
/// the menu bar icon drops it under the icon, the global shortcut centres it
/// on the screen the pointer is on, where the user is already looking.
public enum PanelPlacement: String, CaseIterable, Identifiable, Sendable {
    case byTrigger = "trigger"
    case centered
    case underIcon = "menu-bar"

    /// UserDefaults key holding the raw value.
    public static let key = "panelPlacement"
    public static let `default` = PanelPlacement.byTrigger

    public var id: String { rawValue }

    public static func stored(_ raw: String?) -> PanelPlacement {
        raw.flatMap(PanelPlacement.init(rawValue:)) ?? .default
    }

    public var label: String {
        switch self {
        case .byTrigger: return "Follow how it opens"
        case .centered: return "Always centred"
        case .underIcon: return "Always under the menu bar icon"
        }
    }

    public func centers(fromKeyboard: Bool) -> Bool {
        switch self {
        case .byTrigger: return fromKeyboard
        case .centered: return true
        case .underIcon: return false
        }
    }

    /// Gap between the menu bar icon and the panel, and the panel and the
    /// screen's edges.
    static let gap: CGFloat = 8

    /// The panel's top edge. It stays fixed while the list grows and shrinks,
    /// so a centred panel sits a fifth of the way down the screen instead of
    /// at its middle, where every change in height would move it.
    public static func top(centered: Bool, icon: CGRect, screen: CGRect) -> CGFloat {
        centered ? screen.maxY - (screen.height / 5).rounded() : icon.minY - gap
    }

    /// The panel's left edge: centred on the screen or under the icon, and
    /// never past the screen's sides.
    public static func left(centered: Bool, width: CGFloat, icon: CGRect, screen: CGRect) -> CGFloat {
        let x = (centered ? screen.midX : icon.midX) - width / 2
        return max(screen.minX + 4, min(x, screen.maxX - width - 4))
    }
}
