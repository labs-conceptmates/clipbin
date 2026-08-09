import AppKit

/// Any key combination the user records, not a preset list. Stored as its hardware key code plus
/// the modifier flags, so the binding follows the physical key across input layouts; `label` is
/// whatever that key typed at the moment it was recorded, kept only so the row can display it
/// without translating key codes back through the keyboard layout.
struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags
    var label: String

    /// Apple's order — ⌃⌥⇧⌘ — so a recorded shortcut reads the way the same one does in a menu.
    var display: String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option)  { out += "⌥" }
        if modifiers.contains(.shift)   { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        return out + label
    }

    /// nil for a combination that must not be bound: at least one modifier is required, otherwise
    /// the hotkey would swallow the letter everywhere, in every app.
    static func from(_ event: NSEvent) -> Shortcut? {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !modifiers.isEmpty else { return nil }
        return Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers,
                        label: label(forKeyCode: event.keyCode,
                                     characters: event.charactersIgnoringModifiers))
    }

    /// Named keys type nothing useful (or nothing at all), so they carry a name of their own;
    /// everything else is whatever the key produces unshifted.
    static func label(forKeyCode code: UInt16, characters: String?) -> String {
        let named: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let name = named[code] { return name }
        let typed = (characters ?? "").uppercased()
        return typed.isEmpty ? "Key \(code)" : typed
    }

    // MARK: Storage — "keyCode modifiers label", one line, no plist gymnastics

    var stored: String { "\(keyCode) \(modifiers.rawValue) \(label)" }

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    init?(stored: String) {
        let parts = stored.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3, let keyCode = UInt32(parts[0]), let raw = UInt(parts[1])
        else { return nil }
        self.init(keyCode: keyCode, modifiers: NSEvent.ModifierFlags(rawValue: raw), label: parts[2])
    }
}

/// The actions a shortcut can be bound to. One case per row in Settings, and the same list the
/// hotkey registration walks — adding an action here is all it takes to make it bindable.
enum Hotkey: String, CaseIterable, Identifiable {
    case clipboard, clipboardSearch
    var id: String { rawValue }

    var title: String {
        switch self {
        case .clipboard:       return "Open Clipboard History"
        case .clipboardSearch: return "Search Clipboard & Vault"
        }
    }

    var fallback: Shortcut {
        switch self {
        case .clipboard:       return Shortcut(keyCode: 9,  modifiers: [.control, .shift], label: "V")
        // ⌃⇧Space: the two neighbouring combinations macOS already owns are ⌃Space and ⌃⌥Space
        // (input sources), and ⌘Space is Spotlight's — this is the closest free key to them.
        case .clipboardSearch: return Shortcut(keyCode: 49, modifiers: [.control, .shift], label: "Space")
        }
    }

    var defaultsKey: String { "shortcut_" + rawValue }

    /// nil means the action has no shortcut — either never bound, or cleared on purpose. Unset is
    /// the only case that falls back to the default, so "off" survives a relaunch.
    var current: Shortcut? {
        get {
            guard let stored = UserDefaults.standard.string(forKey: defaultsKey) else { return fallback }
            return Shortcut(stored: stored)
        }
        nonmutating set {
            UserDefaults.standard.set(newValue?.stored ?? "", forKey: defaultsKey)
        }
    }
}
