import SwiftUI

/// One grouped form, three sections. Everything here writes straight through to UserDefaults and
/// takes effect on the spot — there is no Apply button and nothing to save.
struct SettingsView: View {
    @ObservedObject private var clipboard = ClipboardHistory.shared
    @ObservedObject private var vault = ClipboardVault.shared

    @State private var launchError: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: launchAtLoginBinding) {
                    Text("Open at Login")
                    Text(launchError ?? "Clipbin starts hidden in the menu bar when you log in.")
                        .font(.callout)
                        .foregroundStyle(launchError == nil ? .secondary : Color.red)
                }
            } header: {
                Text("General")
            }

            Section {
                Picker("History Size", selection: limitBinding) {
                    ForEach(ClipboardHistory.limitOptions, id: \.self) { Text("\($0) copies").tag($0) }
                }
                Toggle(isOn: captureImagesBinding) {
                    Text("Capture Images")
                    Text("Copied images are kept as a thumbnail plus their original bytes on disk. Off records text only.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: privacyBinding) {
                    Text("Ignore Passwords and Transient Copies")
                    Text("Skips anything a password manager marks concealed, and anything an app puts on the pasteboard as a side effect. Leave this on.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: spotlightBinding) {
                    Text("Find Vault Items in Spotlight")
                    Text("Indexes the Vault — not the history — so ⌘Space finds a saved snippet and ↩ copies it. Off removes everything Clipbin has indexed.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Clipboard")
            } footer: {
                Text("Pinned rows don't count against the history size, and the Vault is kept regardless. History itself starts empty at every launch — anything worth keeping goes in the Vault.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(Hotkey.allCases) { hotkey in
                    HStack {
                        Text(hotkey.title)
                        Spacer()
                        ShortcutRecorder(shortcut: shortcutBinding(hotkey))
                    }
                }
            } header: {
                Text("Keyboard Shortcuts")
            } footer: {
                Text("Click a shortcut and press the keys you want — any combination with ⌘, ⌥, ⌃ or ⇧. They work from any app. A combination another app already owns can't be registered, so if one does nothing, record a different one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text("\(clipboard.entries.count) in history, \(vault.items.count) in the Vault")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear History") { clipboard.clear() }
                        .disabled(clipboard.entries.isEmpty)
                    Button("Empty Vault…", role: .destructive) { AppDelegate.confirmEmptyVault() }
                        .disabled(vault.items.isEmpty)
                }
            } header: {
                Text("Storage")
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(get: { LaunchAtLogin.enabled },
                set: { launchError = LaunchAtLogin.set($0) })
    }

    /// Lowering the limit trims what is already on screen rather than waiting for the next copy.
    private var limitBinding: Binding<Int> {
        Binding(get: { ClipboardHistory.limit },
                set: { ClipboardHistory.limit = $0; clipboard.trim() })
    }

    private var captureImagesBinding: Binding<Bool> {
        Binding(get: { ClipboardHistory.capturesImages },
                set: { ClipboardHistory.capturesImages = $0 })
    }

    private var privacyBinding: Binding<Bool> {
        Binding(get: { ClipboardHistory.ignoresPrivateCopies },
                set: { ClipboardHistory.ignoresPrivateCopies = $0 })
    }

    /// Switching this on has to index what is already saved, and switching it off has to take it
    /// back out of the system index — neither happens by itself.
    private var spotlightBinding: Binding<Bool> {
        Binding(get: { SpotlightIndex.enabled },
                set: { on in
                    SpotlightIndex.enabled = on
                    on ? SpotlightIndex.sync(vault.items) : SpotlightIndex.clear()
                })
    }

    private func shortcutBinding(_ hotkey: Hotkey) -> Binding<Shortcut?> {
        Binding(get: { hotkey.current },
                set: { hotkey.current = $0; AppDelegate.shared?.updateShortcuts() })
    }
}

/// A key-combination field: click it, press the keys. Escape cancels, the ✕ removes the binding.
/// Recording, rather than a list of presets — every other Mac app lets you pick your own, and the
/// preset that avoids every conflict on someone else's keyboard doesn't exist.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if recording { stop() } else { start() }
            } label: {
                Text(recording ? "Press keys…" : (shortcut?.display ?? "Not set"))
                    .frame(minWidth: 90)
                    .monospacedDigit()
            }
            .buttonStyle(.bordered)
            .tint(recording ? Color.accentColor : nil)

            Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(shortcut == nil || recording ? 0 : 1)
                .disabled(shortcut == nil || recording)
                .help("Remove this shortcut")
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        // A registered hot key is swallowed by the window server before any monitor in this app
        // sees it, so re-recording over an existing shortcut only works with them all switched off.
        HotkeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }                 // Escape cancels
            guard let recorded = Shortcut.from(event) else { return nil }  // no modifier — keep waiting
            shortcut = recorded
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotkeyCenter.shared.resume()
    }
}
