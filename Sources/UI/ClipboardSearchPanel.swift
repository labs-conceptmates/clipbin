import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A Spotlight-shaped way into the clipboard: one hotkey, type to narrow, ↩ to copy. The menu-bar
/// popover is fine for "what did I copy a minute ago"; it is useless for "where is that URL from
/// forty copies ago", because it is anchored to an icon, has no field to type in, and closes the
/// moment anything else is clicked.
///
/// A borderless floating `NSPanel` rather than a window: it must appear over full-screen apps
/// without switching spaces, and it must go away the instant it loses focus — both are panel
/// behaviours, and neither is worth hand-rolling on top of `NSWindow`.
final class ClipboardSearchPanel: NSPanel {
    static let shared = ClipboardSearchPanel()

    private let model = ClipboardSearchModel()
    /// Arrow keys, ⏎ and ⇥ all belong to the focused text field once it has focus, so they are
    /// intercepted before the field ever sees them. A local monitor is the only place that can
    /// happen without subclassing NSTextView.
    private var keyMonitor: Any?

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .modalPanel
        // Over full-screen apps and on whichever space is current, the way Spotlight is.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isRestorable = false
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        appearance = NSAppearance(named: .darkAqua)

        let hosting = NSHostingView(rootView: ClipboardSearchView(model: model))
        hosting.autoresizingMask = [.width, .height]
        contentView = hosting

        model.onClose = { [weak self] in self?.hide() }
    }

    /// Borderless windows refuse key by default, which would leave the search field untypeable.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static func toggle() {
        shared.isVisible ? shared.hide() : shared.show()
    }

    /// Open on a given tab. Always shows rather than toggling — it is reached from a button that
    /// says "expand", and expanding something into nothing is not a useful answer.
    static func show(category: ClipboardCategory) {
        shared.show()
        shared.model.category = category
    }

    func show() {
        model.reset()
        position()
        // Before the activation below, or the app a pick should be pasted into is already gone.
        Paster.rememberFrontmost()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        orderOut(nil)
        // An accessory app that stays active leaves the previous app without focus, so the copy
        // the panel just made cannot be pasted anywhere. Handing activation back is the whole
        // point of the panel closing.
        NSApp.deactivate()
    }

    /// Spotlight's position, not the screen centre: a list that grows downwards from the middle
    /// of the display runs off the bottom edge.
    private func position() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2,
                               y: frame.maxY - self.frame.height - frame.height * 0.14))
    }

    override func resignKey() {
        super.resignKey()
        // Click anywhere else and it goes away — the same contract as the menu-bar popover.
        if isVisible { hide() }
    }

    override func cancelOperation(_ sender: Any?) { hide() }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isKeyWindow else { return event }
            switch event.keyCode {
            case 125: self.model.move(1);  return nil      // ↓
            case 126: self.model.move(-1); return nil      // ↑
            case 36, 76:                                   // ↩ / numpad enter
                self.model.activate(); return nil
            case 48:                                       // ⇥ — cycles the category tabs
                self.model.cycleCategory(by: event.modifierFlags.contains(.shift) ? -1 : 1)
                return nil
            case 53: self.hide(); return nil               // ⎋
            default: return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

// MARK: - Drop feedback

/// What a drag looks like when it is over a drop target.
///
/// A border that changes colour tells you the drop is legal but nothing about the drop being
/// *wanted*. This breathes instead: the dashes crawl toward the panel, an accent wash pulses under
/// them, and the whole thing lifts slightly — the reading is "come in", not "input accepted".
///
/// All of it is one shape, one fill and a shadow, so an idle panel costs nothing and a targeted one
/// costs a compositor animation rather than a redraw.
struct DropHalo: ViewModifier {
    let active: Bool
    var cornerRadius: CGFloat = 16

    @State private var phase: CGFloat = 0
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                // Under the border, over the material: a wash the drop lands "into".
                shape.fill(Color.accentColor.opacity(active ? (breathing ? 0.18 : 0.07) : 0))
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(active ? Color.accentColor : Color.white.opacity(0.12),
                                   style: StrokeStyle(lineWidth: active ? 2 : 1,
                                                      dash: active ? [7, 5] : [],
                                                      dashPhase: phase))
                    .allowsHitTesting(false)
            }
            .shadow(color: .accentColor.opacity(active ? (breathing ? 0.5 : 0.2) : 0),
                    radius: active ? 26 : 0)
            .scaleEffect(active ? 1.015 : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.7), value: active)
            .onChange(of: active) { _, targeted in
                guard targeted, !reduceMotion else {
                    // Land the repeating animations rather than leaving them running against an
                    // invisible border — a `repeatForever` does not stop on its own.
                    withAnimation(.easeOut(duration: 0.2)) { breathing = false }
                    phase = 0
                    return
                }
                withAnimation(.linear(duration: 0.55).repeatForever(autoreverses: false)) {
                    phase = -24            // negative: the dashes crawl inward
                }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                    breathing = true
                }
            }
    }
}

// MARK: - Model

/// Selection and query live here rather than in `@State` so the panel's key monitor — which is
/// AppKit, outside any SwiftUI view — can drive them.
@MainActor
final class ClipboardSearchModel: ObservableObject {
    @Published var query = ""
    @Published var category: ClipboardCategory = .all
    @Published var selection = 0

    var onClose: (() -> Void)?

    func results(history: [ClipboardEntry], vault: [ClipboardEntry]) -> [ClipboardEntry] {
        ClipboardSearch.filter(category == .vault ? vault : history,
                               query: query, category: category)
    }

    private var current: [ClipboardEntry] {
        results(history: ClipboardHistory.shared.ordered, vault: ClipboardVault.shared.items)
    }

    func reset() {
        query = ""
        selection = 0
    }

    /// Clamped rather than wrapped: holding ↓ at the bottom of a list that jumps back to the top
    /// is how you copy the wrong thing.
    func move(_ delta: Int) {
        let count = current.count
        guard count > 0 else { selection = 0; return }
        selection = min(max(selection + delta, 0), count - 1)
    }

    func cycleCategory(by delta: Int) {
        let all = ClipboardCategory.allCases
        guard let index = all.firstIndex(of: category) else { return }
        category = all[(index + delta + all.count) % all.count]
        selection = 0
    }

    /// ↩ — paste the highlighted entry into whatever was in front.
    func activate() {
        let entries = current
        guard entries.indices.contains(selection) else { return }
        paste(entries[selection])
    }

    /// Copy, get out of the way, then press ⌘V where the cursor already was. Picking a row means
    /// "put this back where I was typing" — landing it on the pasteboard and leaving the paste to
    /// the user is half of that. Falls back to copy-only when Accessibility isn't granted.
    func paste(_ entry: ClipboardEntry) {
        ClipboardHistory.shared.copy(entry)
        onClose?()
        Paster.paste()
    }

    func close() { onClose?() }
}

// MARK: - View

struct ClipboardSearchView: View {
    @ObservedObject var model: ClipboardSearchModel
    @ObservedObject private var clipboard = ClipboardHistory.shared
    @ObservedObject private var vault = ClipboardVault.shared

    @FocusState private var focused: Bool
    @State private var hovered: UUID?
    @State private var dropTargeted = false

    private var results: [ClipboardEntry] {
        model.results(history: clipboard.ordered, vault: vault.items)
    }

    var body: some View {
        VStack(spacing: 0) {
            field
            tabs.glassGroup(spacing: 6)   // the four tab capsules refract as one pane, not four
            Divider().opacity(0.4)
            list
            footer
        }
        // Real Liquid Glass on Tahoe, `.ultraThinMaterial` on Sonoma and Sequoia. The panel floats
        // over whatever app is frontmost, which is exactly the case the material was made for.
        .glassCard(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .modifier(DropHalo(active: dropTargeted, cornerRadius: 16))
        // Anything dropped on the panel is kept — that is what the vault is for, and a drag has
        // no other meaning here. Text and files both, so a selection from a browser and a file
        // from Finder work the same way.
        .onDrop(of: [UTType.fileURL, UTType.text, UTType.utf8PlainText],
                isTargeted: $dropTargeted) { providers in
            keep(providers)
            return true
        }
        .onAppear { focused = true }
    }

    // MARK: Field

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
            // .plain, not the default rounded box: a bordered field inside a floating glass panel
            // reads as a form. This is one line of type on a surface, like Spotlight's.
            TextField("Search clipboard…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .regular))
                .focused($focused)
                .onChange(of: model.query) { model.selection = 0 }
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            Text("\(results.count)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: Tabs

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(ClipboardCategory.allCases) { category in
                let selected = model.category == category
                Button {
                    model.category = category
                    model.selection = 0
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: category.symbol).font(.system(size: 9, weight: .semibold))
                        Text(category.title).font(.system(size: 11, weight: selected ? .semibold : .medium))
                        // Concrete colours, not `.tertiary`: a hierarchical style over a filled
                        // capsule comes out too faint to read the number off.
                        Text("\(count(category))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? Color.white.opacity(0.7)
                                                      : Color.primary.opacity(0.5))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    // Filled, not tinted. A 0.18 accent wash behind accent-coloured text is the
                    // same reading as an unselected tab in a dark panel — the selected tab has to
                    // be the one solid shape in the row.
                    .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.75))
                    .glassControl(Capsule(), tint: selected ? .accentColor : nil,
                                  fallback: selected ? Color.accentColor
                                                     : Color.primary.opacity(0.07))
                }
                .buttonStyle(.plain)
                .help(category == .vault ? "Saved forever — drag anything in to keep it"
                                         : "Show \(category.title.lowercased())")
            }
            Spacer()
            if model.category == .vault, !vault.items.isEmpty {
                Button("Empty Vault") { vault.clear() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private func count(_ category: ClipboardCategory) -> Int {
        ClipboardSearch.filter(category == .vault ? vault.items : clipboard.ordered,
                               query: model.query, category: category).count
    }

    // MARK: Results

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                        row(entry, index: index).id(entry.id)
                    }
                    if results.isEmpty { empty }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            // Keyboard selection that scrolls off the top of its own list is the classic way a
            // Spotlight clone stops feeling like one.
            .onChange(of: model.selection) {
                guard results.indices.contains(model.selection) else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(results[model.selection].id, anchor: .center)
                }
            }
        }
        .frame(height: 300)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: model.category == .vault ? "lock.open" : "magnifyingglass")
                .font(.system(size: 26))
                .foregroundStyle(.quaternary)
            Text(emptyMessage)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    private var emptyMessage: String {
        if !model.query.isEmpty { return "Nothing matches “\(model.query)”" }
        return model.category == .vault
            ? "Drag anything here to keep it forever"
            : "Copy some text or an image to see it here"
    }

    @ViewBuilder
    private func row(_ entry: ClipboardEntry, index: Int) -> some View {
        switch entry.kind {
        case .text(let text):     rowBody(entry, index: index).draggable(text)
        case .image:
            if let url = entry.fileURL { rowBody(entry, index: index).draggable(url) }
            else { rowBody(entry, index: index) }
        }
    }

    private func rowBody(_ entry: ClipboardEntry, index: Int) -> some View {
        let selected = index == model.selection
        let saved = vault.contains(entry)
        return HStack(spacing: 10) {
            glyph(entry)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.summary)
                    .font(.system(size: 13))
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(Self.relativeFormatter.localizedString(for: entry.date, relativeTo: Date()))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if model.category == .vault {
                iconButton("trash", help: "Remove from Vault") { vault.remove(entry) }
            } else {
                iconButton(saved ? "bookmark.fill" : "bookmark",
                           help: saved ? "In Vault" : "Save to Vault",
                           tinted: saved) { saved ? vault.remove(entry) : vault.save(entry) }
            }
            // The escape hatch from the row's own click: copy without pasting, for when the
            // destination isn't the app you came from.
            iconButton("doc.on.doc", help: "Copy only") {
                ClipboardHistory.shared.copy(entry)
                model.close()
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(selected ? Color.accentColor.opacity(0.22)
                             : (hovered == entry.id ? Color.primary.opacity(0.07) : .clear),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering in
            hovered = hovering ? entry.id : nil
            // Hover moves the selection, so ↩ always copies whatever is under the cursor —
            // a mouse and the keyboard pointing at two different rows is how mis-pastes happen.
            if hovering { model.selection = index }
        }
        .onTapGesture { model.paste(entry) }
        .help("Click to paste into the app you came from")
        .contextMenu {
            Button("Paste") { model.paste(entry) }
            Button("Copy") { ClipboardHistory.shared.copy(entry); model.close() }
            if model.category == .vault {
                Button("Remove from Vault", role: .destructive) { vault.remove(entry) }
            } else {
                Button(saved ? "Remove from Vault" : "Save to Vault") {
                    saved ? vault.remove(entry) : vault.save(entry)
                }
                Divider()
                Button("Remove", role: .destructive) { clipboard.remove(entry) }
            }
        }
    }

    @ViewBuilder
    private func glyph(_ entry: ClipboardEntry) -> some View {
        if let thumbnail = entry.thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
        }
    }

    private func iconButton(_ symbol: String, help: String, tinted: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .glassControl(Circle(), tint: tinted ? .accentColor : nil,
                              fallback: Color.primary.opacity(0.08))
        }
        .buttonStyle(.plain)
        .foregroundStyle(tinted ? Color.accentColor : .secondary)
        .help(help)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("↑↓", "Move")
            hint("↩", "Paste")
            hint("⇥", "Category")
            hint("⎋", "Close")
            Spacer()
            Text("Drag in to save · drag out to paste")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.04))
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(what).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    /// Same reasoning as the history list: a formatted string computed once, not a live-updating
    /// relative `Text` that redraws every row once a second.
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private func keep(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    DispatchQueue.main.async { vault.saveFile(at: url) }
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    DispatchQueue.main.async { vault.saveText(text) }
                }
            }
        }
        model.category = .vault
    }
}
