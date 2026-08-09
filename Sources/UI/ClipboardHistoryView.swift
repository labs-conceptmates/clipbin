import AppKit
import SwiftUI

/// The popover hanging off the menu-bar icon: the four category tabs, the rows, and the two
/// buttons that hand off to the full search panel. Anything older than the history's limit, or
/// filed away in the Vault, is behind those.
struct ClipboardHistoryView: View {
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject private var vault = ClipboardVault.shared

    @State private var hoveredEntry: UUID?
    /// The same four tabs the search panel uses, and the same filter behind them.
    @State private var category: ClipboardCategory = .all

    /// `.vault` reads a different list than the other three; everything else is a filter over
    /// history. No query here — the popover's search is the expand button.
    private var shown: [ClipboardEntry] {
        ClipboardSearch.filter(category == .vault ? vault.items : clipboard.ordered,
                               query: "", category: category)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    var body: some View {
        list.glassGroup()
    }

    private var list: some View {
        VStack(spacing: 0) {
            header
            tabs
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(shown) { entry in row(entry) }
                    if shown.isEmpty {
                        Text(category == .vault
                             ? "Bookmark a copy to keep it here for good"
                             : "Copy some text or an image to see it here")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 60)
                    }
                }
            }
        }
        .padding(14)
        // Height follows the content and only stops at 420 — a fixed height leaves a tall band of
        // empty panel under a two-item history. `maxHeight` alone is enough because a ScrollView's
        // ideal height is its content's.
        .frame(width: 320)
        .frame(maxHeight: 420)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Clipboard History").font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 4)
            Button { AppDelegate.shared?.searchClipboard() } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .glassControl(Circle(), fallback: Color.primary.opacity(0.08))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Search clipboard & Vault (\(Hotkey.clipboardSearch.current?.display ?? "⌃⇧Space"))")
            // Same panel, but opened on the tab you are already looking at rather than back on
            // All — expanding a view should give you more of it, not a different one.
            Button { AppDelegate.shared?.expandClipboard(to: category) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .glassControl(Circle(), fallback: Color.primary.opacity(0.08))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Expand to the full window")
            Button { AppDelegate.shared?.showSettings() } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .glassControl(Circle(), fallback: Color.primary.opacity(0.08))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings — or right-click the menu bar icon for the quick toggles")
            Button("Clear") {
                category == .vault ? AppDelegate.confirmEmptyVault() : clipboard.clear()
            }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .disabled(category == .vault ? vault.items.isEmpty : clipboard.entries.isEmpty)
        }
        .padding(.bottom, 8)
    }

    /// Deliberately smaller than the search panel's version of the same row: this is a popover
    /// hanging off a menu bar icon, and a full-size segmented control in it would take the space
    /// of two entries. Glyph plus count, with the title only on the selected one.
    private var tabs: some View {
        HStack(spacing: 3) {
            ForEach(ClipboardCategory.allCases) { option in
                let selected = category == option
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { category = option }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: option.symbol).font(.system(size: 9, weight: .semibold))
                        if selected {
                            Text(option.title).font(.system(size: 10, weight: .semibold))
                        }
                        // Same reason as the search panel's tabs: a hierarchical style over a
                        // filled capsule is too faint to read the number off.
                        Text("\(count(option))")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(selected ? Color.white.opacity(0.7)
                                                      : Color.primary.opacity(0.5))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .glassControl(Capsule(), tint: selected ? .accentColor : nil,
                                  fallback: selected ? Color.accentColor
                                                     : Color.primary.opacity(0.06))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(option == .vault ? "Saved forever — bookmark a row to keep it"
                                       : "Show \(option.title.lowercased())")
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 8)
    }

    private func count(_ option: ClipboardCategory) -> Int {
        ClipboardSearch.filter(option == .vault ? vault.items : clipboard.ordered,
                               query: "", category: option).count
    }

    /// Draggable straight out of the popover into whatever it's dropped on — a text editor, Mail,
    /// Finder. Text drags as text; an image drags as its original file (its cached bytes on disk),
    /// which is what lets a drop target treat it as a real image instead of a plain string.
    @ViewBuilder
    private func row(_ entry: ClipboardEntry) -> some View {
        switch entry.kind {
        case .text(let text):
            rowBody(entry).draggable(text)
        case .image:
            if let url = entry.fileURL {
                rowBody(entry).draggable(url)
            } else {
                rowBody(entry)
            }
        }
    }

    private func rowBody(_ entry: ClipboardEntry) -> some View {
        let hot = hoveredEntry == entry.id
        let saved = vault.contains(entry)
        return HStack(spacing: 8) {
            glyph(entry)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.summary)
                    .font(.system(size: 13))
                    .lineLimit(2)
                    .truncationMode(.tail)
                // A plain formatted string, not `Text(date, style: .relative)` — that variant
                // re-renders itself once a second for as long as the popover is open, which for
                // a list of entries is a steady, pointless redraw cost. This computes once and
                // only refreshes when the row naturally redraws (a new copy, a hover, a remove).
                Text(Self.relativeFormatter.localizedString(for: entry.date, relativeTo: Date()))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            // Pinning is the cheap version of the Vault: no second list to manage, it just stops
            // this row falling off the bottom while you are still using it. Hidden on the Vault
            // tab, where the row is a vault item and there is no history entry to pin.
            if category != .vault {
                rowButton(entry.isPinned ? "pin.fill" : "pin",
                          help: entry.isPinned ? "Unpin" : "Pin to the top",
                          hot: hot, tinted: entry.isPinned) { clipboard.togglePin(entry) }
            }
            // History evicts past its limit and starts empty on every launch — the bookmark is the
            // one place a copy can be put that survives both.
            rowButton(saved ? "bookmark.fill" : "bookmark",
                      help: saved ? "Saved in Vault" : "Save to Vault",
                      hot: hot, tinted: saved) { saved ? vault.remove(entry) : vault.save(entry) }
            rowButton("square.and.arrow.up", help: "Share…", hot: hot) { share(entry) }
            // On the Vault tab the row is a vault item, and removing it from a history list it is
            // not in would have done nothing at all.
            rowButton("xmark", help: category == .vault ? "Remove from Vault" : "Remove",
                      hot: hot) {
                category == .vault ? vault.remove(entry) : clipboard.remove(entry)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(hot ? Color.primary.opacity(0.07) : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hoveredEntry = $0 ? entry.id : nil }
        .onTapGesture { clipboard.copy(entry) }
        .contextMenu {
            Button("Copy") { clipboard.copy(entry) }
            if category != .vault {
                Button(entry.isPinned ? "Unpin" : "Pin to the top") { clipboard.togglePin(entry) }
            }
            Button(saved ? "Remove from Vault" : "Save to Vault") {
                saved ? vault.remove(entry) : vault.save(entry)
            }
            Button("Share…") { share(entry) }
            Divider()
            Button("Remove", role: .destructive) {
                category == .vault ? vault.remove(entry) : clipboard.remove(entry)
            }
        }
        .help("Click to copy")
    }

    private func rowButton(_ symbol: String, help: String, hot: Bool, tinted: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .frame(width: 18, height: 18)
                .glassControl(Circle(), tint: tinted ? .accentColor : nil,
                              fallback: hot ? Color.primary.opacity(0.14) : Color.primary.opacity(0.06))
        }
        .buttonStyle(.plain)
        .foregroundStyle(tinted ? Color.accentColor : .secondary)
        .help(help)
    }

    @ViewBuilder
    private func glyph(_ entry: ClipboardEntry) -> some View {
        if let thumbnail = entry.thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
        }
    }

    /// The system share sheet, anchored to the key window since a SwiftUI Button has no NSView
    /// of its own to anchor a popover-style picker to.
    private func share(_ entry: ClipboardEntry) {
        let items: [Any]
        switch entry.kind {
        case .text(let text): items = [text]
        case .image:          items = entry.fileURL.map { [$0] } ?? []
        }
        guard !items.isEmpty, let view = NSApp.keyWindow?.contentView else { return }
        NSSharingServicePicker(items: items).show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }
}
