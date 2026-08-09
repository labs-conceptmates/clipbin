import Cocoa
import Combine
import CoreSpotlight
import SwiftUI

/// Clipbin is one menu-bar icon and nothing else: no Dock tile, no main window. The icon opens the
/// history popover, right-click gives the menu, and a drag onto it saves to the Vault.
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) var shared: AppDelegate?

    /// Variable, not square: a square item is exactly one icon wide, so the "Drop to Vault" label
    /// would have nowhere to be drawn. It shrinks back to icon width whenever the title is empty.
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ note: Notification) {
        AppDelegate.shared = self

        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: ClipboardHistoryView(clipboard: ClipboardHistory.shared))

        // A status item can have a menu or an action, never both — so the right-click menu
        // is popped by hand and the left click opens the popover.
        if let button = statusItem.button {
            button.action = #selector(statusClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Clipbin"
            // Drop target for the Vault. Full-bounds and autoresized, so it keeps covering the
            // button when the item's width changes.
            let drop = ClipboardDropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onHover = { [weak self] over in
                self?.statusLabel(over ? "Drop to Vault" : nil, symbol: "bookmark")
            }
            drop.onSave = { [weak self] in self?.flashSaved() }
            button.addSubview(drop)
        }

        updateIcon(count: ClipboardHistory.shared.entries.count)
        ClipboardHistory.shared.$entries
            .receive(on: DispatchQueue.main)
            .sink { [weak self] entries in self?.updateIcon(count: entries.count) }
            .store(in: &cancellables)

        updateShortcuts()
        ClipboardHistory.shared.start()
        // The system index outlives the app, so a Vault file deleted by hand between launches
        // would still be findable. One reconcile at launch; a no-op when the setting is off.
        SpotlightIndex.sync(ClipboardVault.shared.items)

        if CommandLine.arguments.contains("--settings") { showSettings() }
    }

    /// Opening the app when it is already running — double-clicking it in Finder, or from
    /// Spotlight. With no Dock icon there is nothing to bring forward, so the useful answer is
    /// the history itself rather than a silent no-op that reads as "the app didn't launch".
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPopover()
        return true
    }

    /// A Vault row picked out of Spotlight. Copying it is the whole point — the alternative is
    /// opening a window to show someone the thing they just searched for and found.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let entry = ClipboardVault.shared.item(id: id) else { return false }
        ClipboardHistory.shared.copy(entry)
        statusLabel("Copied", symbol: "doc.on.doc.fill")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.statusLabel(nil) }
        return true
    }

    // MARK: Status item

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            statusItem.menu = contextMenu()
            statusItem.button?.performClick(nil)   // pops the menu…
            statusItem.menu = nil                  // …then hands the click back to the action
            return
        }
        popover.isShown ? popover.performClose(nil) : showPopover()
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Clipboard History…", action: #selector(clipboardClicked),
                                keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Search Clipboard…", action: #selector(searchClipboard),
                                keyEquivalent: ""))
        menu.addItem(.separator())

        // The settings that get changed often are here, one click deep, rather than behind a
        // window — a menu-bar app whose every preference costs a window is a menu-bar app people
        // stop adjusting. The window is still there for the shortcut recorders, which need one.
        let settings = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        settings.submenu = settingsMenu()
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "All Settings…", action: #selector(showSettings),
                                keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Clipbin", action: #selector(NSApp.terminate(_:)),
                                keyEquivalent: "q"))
        menu.items.forEach { $0.target = $0.action == #selector(NSApp.terminate(_:)) ? nil : self }
        return menu
    }

    /// Rebuilt every time it is popped, so the checkmarks are read off the current values rather
    /// than kept in sync by hand.
    private func settingsMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(check("Capture Images", #selector(toggleCaptureImages),
                           on: ClipboardHistory.capturesImages))
        menu.addItem(check("Ignore Passwords and Transient Copies", #selector(togglePrivacy),
                           on: ClipboardHistory.ignoresPrivateCopies))
        menu.addItem(check("Find Vault Items in Spotlight", #selector(toggleSpotlight),
                           on: SpotlightIndex.enabled))

        let size = NSMenuItem(title: "History Size", action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        for option in ClipboardHistory.limitOptions {
            let item = check("\(option) copies", #selector(setHistorySize(_:)),
                             on: option == ClipboardHistory.limit)
            item.representedObject = option
            sizes.addItem(item)
        }
        size.submenu = sizes
        menu.addItem(size)

        menu.addItem(.separator())
        menu.addItem(check("Open at Login", #selector(toggleLaunchAtLogin), on: LaunchAtLogin.enabled))
        menu.addItem(.separator())

        let clear = NSMenuItem(title: "Clear History", action: #selector(clearHistory),
                               keyEquivalent: "")
        clear.isEnabled = !ClipboardHistory.shared.entries.isEmpty
        menu.addItem(clear)
        let empty = NSMenuItem(title: "Empty Vault…", action: #selector(emptyVault),
                               keyEquivalent: "")
        empty.isEnabled = !ClipboardVault.shared.items.isEmpty
        menu.addItem(empty)

        // A submenu does not inherit the parent's targets, and `autoenablesItems` would override
        // the two `isEnabled` above by asking a validator this app doesn't have.
        menu.autoenablesItems = false
        menu.items.forEach { $0.target = self }
        return menu
    }

    private func check(_ title: String, _ action: Selector, on: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.state = on ? .on : .off
        return item
    }

    // MARK: Settings actions — the menu and the window write to the same defaults

    @objc private func toggleCaptureImages() { ClipboardHistory.capturesImages.toggle() }

    @objc private func togglePrivacy() { ClipboardHistory.ignoresPrivateCopies.toggle() }

    @objc private func toggleSpotlight() {
        SpotlightIndex.enabled.toggle()
        SpotlightIndex.enabled ? SpotlightIndex.sync(ClipboardVault.shared.items)
                               : SpotlightIndex.clear()
    }

    @objc private func setHistorySize(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? Int else { return }
        ClipboardHistory.limit = size
        ClipboardHistory.shared.trim()
    }

    @objc private func toggleLaunchAtLogin() {
        // The menu has nowhere to show the failure the Settings window puts under the toggle, so
        // an error gets an alert rather than a checkmark that silently doesn't stick.
        guard let error = LaunchAtLogin.set(!LaunchAtLogin.enabled) else { return }
        let alert = NSAlert()
        alert.messageText = "Couldn't change the login item"
        alert.informativeText = error
        alert.runModal()
    }

    @objc private func clearHistory() { ClipboardHistory.shared.clear() }

    @objc private func emptyVault() { Self.confirmEmptyVault() }

    /// The Vault's whole promise is that things put in it stay there, so the one action that
    /// breaks that promise asks first — from the menu and from the Settings window alike.
    static func confirmEmptyVault() {
        let count = ClipboardVault.shared.items.count
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Empty the Vault?"
        alert.informativeText =
            "\(count) saved \(count == 1 ? "item" : "items") will be deleted, along with their files. This cannot be undone."
        alert.addButton(withTitle: "Empty Vault")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        ClipboardVault.shared.clear()
    }

    @objc private func clipboardClicked() { showPopover() }

    func showPopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { return }
        // Recorded here too, not just in the panel: opening the panel out of the popover would
        // otherwise find Clipbin in front and have nowhere to paste.
        Paster.rememberFrontmost()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// The search panel and the popover are two views of the same history, so opening one closes
    /// the other — leaving both up puts two lists of the same thing on screen.
    @objc func searchClipboard() {
        popover.performClose(nil)
        ClipboardSearchPanel.toggle()
    }

    /// The popover's expand button. Same panel, opened on the tab the popover was showing.
    func expandClipboard(to category: ClipboardCategory) {
        popover.performClose(nil)
        ClipboardSearchPanel.show(category: category)
    }

    /// The status item is square by default — one icon wide, with nowhere to put a word. While a
    /// drag is overhead (and for a moment after it lands) it grows to fit a label and shrinks
    /// straight back. `nil` puts the plain clipboard icon back.
    private func statusLabel(_ text: String?, symbol: String? = nil) {
        guard let button = statusItem.button else { return }
        guard let text else {
            button.title = ""
            button.imagePosition = .imageOnly
            statusItem.length = NSStatusItem.squareLength
            updateIcon(count: ClipboardHistory.shared.entries.count)
            return
        }
        statusItem.length = NSStatusItem.variableLength
        if let symbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
            image?.isTemplate = true
            button.image = image
        }
        button.imagePosition = .imageLeading
        button.font = .systemFont(ofSize: 11, weight: .medium)
        button.title = " " + text
    }

    /// A drop onto the menu bar has no window to show a result in, so the icon is the receipt:
    /// it says so for a moment, then goes back to being the clipboard.
    private func flashSaved() {
        statusLabel("Saved to Vault", symbol: "bookmark.fill")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.statusLabel(nil)
        }
    }

    /// SF Symbol template image — renders correctly in light/dark menu bars, unlike a text glyph.
    private func updateIcon(count: Int) {
        let image = NSImage(systemSymbolName: count == 0 ? "doc.on.clipboard" : "doc.on.clipboard.fill",
                            accessibilityDescription: "Clipbin")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    // MARK: Shortcuts

    /// Registers every bound shortcut with the window server. Call after any of them changes.
    func updateShortcuts() {
        HotkeyCenter.shared.register(Hotkey.allCases.compactMap { hotkey in
            hotkey.current.map { ($0, { [weak self] in self?.perform(hotkey) }) }
        })
    }

    private func perform(_ hotkey: Hotkey) {
        switch hotkey {
        case .clipboard:       showPopover()
        case .clipboardSearch: ClipboardSearchPanel.toggle()
        }
    }

    // MARK: Settings

    @objc func showSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Clipbin Settings"
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            let hosting = NSHostingView(rootView: SettingsView())
            hosting.autoresizingMask = [.width, .height]
            window.contentView = hosting
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Tear the SwiftUI hierarchy down on close. Keeping it alive costs several MB resident for a
    /// window nobody is looking at, and this app's whole point is being cheap.
    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === settingsWindow else { return }
        settingsWindow?.contentView = nil
        settingsWindow = nil
    }
}

if CommandLine.arguments.contains("--selftest") { SelfTest.run() }

// Before the duplicate-instance guard below: the probe is meant to be run against a Clipbin that
// is already up, which is the only state in which the index has anything in it.
if let flag = CommandLine.arguments.firstIndex(of: "--spotlight-query"),
   CommandLine.arguments.count > flag + 1 {
    SpotlightIndex.probe(CommandLine.arguments[flag + 1])
}

// A duplicate launch — relaunching a dev build without quitting the last one, a stray
// double-open — would put a second icon in the menu bar polling the same pasteboard and
// recording every copy twice. Whichever instance already owns the menu bar wins.
if NSRunningApplication.runningApplications(
    withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").count > 1 {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu-bar only, no Dock icon
app.run()
