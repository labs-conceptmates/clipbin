import AppKit

/// Puts a picked entry back into the app you were typing in, instead of only onto the pasteboard.
///
/// macOS has no "paste into that app" API — the only way in is to hand focus back and synthesise
/// ⌘V there, which is what every clipboard manager does. Two things have to be true for it to
/// work: the frontmost app is remembered *before* Clipbin steals focus, and the app has been
/// granted Accessibility, since posting a keystroke into someone else's process is exactly what
/// that permission gates.
enum Paster {
    /// Whoever was in front when the panel (or popover) opened. Nil on first launch, and whenever
    /// Clipbin itself was already frontmost.
    private static var previous: NSRunningApplication?

    /// Call before activating any Clipbin UI — afterwards the frontmost app is Clipbin, and the
    /// app worth pasting into is gone. Clipbin itself is never recorded, so opening the panel out
    /// of the popover keeps whatever was in front before the popover.
    static func rememberFrontmost() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        previous = front
    }

    /// Accessibility trust. `prompt` puts up the system dialog with the "Open System Settings"
    /// button, which is the only way a user can grant it — there is no API that does it directly.
    @discardableResult
    static func requestAccess(prompt: Bool) -> Bool {
        AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary)
    }

    /// Hands focus back and presses ⌘V there. A no-op without Accessibility beyond the one-time
    /// prompt — the entry is already on the pasteboard by the time this runs, so the worst case
    /// degrades to the old behaviour of pressing ⌘V yourself.
    static func paste() {
        guard requestAccess(prompt: true), let app = previous else { return }
        app.activate()
        // Activation is asynchronous with no completion to hang this off, and a ⌘V that lands
        // before the other app is front goes to whatever still has focus — i.e. nowhere useful.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { pressCommandV() }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Anything still physically held down — the search hotkey's own ⌃⇧, most likely — is
        // merged into synthetic events by default, which turns ⌘V into ⌃⇧⌘V and pastes nothing.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval)

        let v: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        // The session tap, not the HID tap: this is a keystroke for the frontmost app, not one
        // pretending to come off the keyboard hardware.
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}
