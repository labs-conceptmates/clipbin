import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The clipboard history is a rolling window — wiped on relaunch. The vault is the opposite:
/// whatever is put in it stays until it is taken out, across evictions and across launches. Same
/// `ClipboardEntry` type, so every view that can draw a history row can draw a vault row too; the
/// only real difference is that vault images own a copy of their bytes inside the vault directory
/// rather than pointing at the history cache, which is cleared on start.
final class ClipboardVault: ObservableObject {
    static let shared = ClipboardVault()

    @Published private(set) var items: [ClipboardEntry] = []

    /// ~/Library/Application Support/Clipbin/vault — deliberately a sibling of the history cache
    /// (`…/clipboard`), which `ClipboardHistory.start()` empties on every launch.
    private static let dir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clipbin/vault")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private static var indexFile: URL { dir.appendingPathComponent("index.json") }

    private init() { items = Self.load() }

    // MARK: Saving

    /// Idempotent: saving something already in the vault re-tops it instead of duplicating it.
    func save(_ entry: ClipboardEntry) {
        switch entry.kind {
        case .text(let text):
            saveText(text)
        case .image(let width, let height, let uti):
            if let existing = items.first(where: { $0.id == entry.id }) { retop(existing); return }
            guard let source = entry.fileURL, let copy = Self.copyIntoVault(source) else { return }
            insert(ClipboardEntry(id: entry.id, kind: .image(width: width, height: height, uti: uti),
                                  date: Date(),
                                  thumbnail: entry.thumbnail ?? Self.thumbnail(at: copy),
                                  fileURL: copy))
        }
    }

    func saveText(_ text: String) {
        guard !text.isEmpty else { return }
        if let existing = items.first(where: {
            if case .text(let t) = $0.kind { return t == text }; return false
        }) { retop(existing); return }
        insert(ClipboardEntry(kind: .text(text), date: Date()))
    }

    /// Image bytes with no file behind them — what a drag out of a browser or Preview carries.
    /// Parked in a temp file first so there is exactly one path that puts an image in the vault.
    func saveImageData(_ data: Data, uti: String) {
        let ext = UTType(uti)?.preferredFilenameExtension ?? "png"
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        guard (try? data.write(to: temp)) != nil else { return }
        saveFile(at: temp)
        try? FileManager.default.removeItem(at: temp)
    }

    /// A file dragged in from outside the app — Finder, a browser, another clipboard manager.
    /// Images become image entries; anything else is stored as its path, which is all a text
    /// entry can usefully hold.
    func saveFile(at url: URL) {
        guard let copy = Self.copyIntoVault(url) else { return }
        guard let source = CGImageSourceCreateWithURL(copy as CFURL, nil),
              let uti = CGImageSourceGetType(source) as String? else {
            try? FileManager.default.removeItem(at: copy)
            saveText(url.path)
            return
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        insert(ClipboardEntry(kind: .image(width: props?[kCGImagePropertyPixelWidth] as? Int ?? 0,
                                           height: props?[kCGImagePropertyPixelHeight] as? Int ?? 0,
                                           uti: uti),
                              date: Date(), thumbnail: Self.thumbnail(at: copy), fileURL: copy))
    }

    func contains(_ entry: ClipboardEntry) -> Bool {
        if case .text(let text) = entry.kind {
            return items.contains { if case .text(let t) = $0.kind { return t == text }; return false }
        }
        return items.contains { $0.id == entry.id }
    }

    // MARK: Removing

    func remove(_ entry: ClipboardEntry) {
        items.removeAll { $0.id == entry.id }
        if let url = entry.fileURL { try? FileManager.default.removeItem(at: url) }
        persist()
    }

    func clear() {
        items.forEach { if let url = $0.fileURL { try? FileManager.default.removeItem(at: url) } }
        items.removeAll()
        persist()
    }

    private func insert(_ entry: ClipboardEntry) {
        items.insert(entry, at: 0)
        persist()
    }

    private func retop(_ entry: ClipboardEntry) {
        items.removeAll { $0.id == entry.id }
        items.insert(entry, at: 0)
        persist()
    }

    // MARK: Disk

    /// One row per entry. Images are stored by filename only, so the vault survives the whole
    /// Application Support folder being moved between machines or user accounts.
    private struct Row: Codable {
        var id: UUID
        var date: Date
        var text: String?
        var width: Int?
        var height: Int?
        var uti: String?
        var file: String?
    }

    private func persist() {
        let rows = items.map { entry -> Row in
            switch entry.kind {
            case .text(let text):
                return Row(id: entry.id, date: entry.date, text: text)
            case .image(let width, let height, let uti):
                return Row(id: entry.id, date: entry.date, width: width, height: height,
                           uti: uti, file: entry.fileURL?.lastPathComponent)
            }
        }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        try? data.write(to: Self.indexFile, options: .atomic)
        // Every path that changes the vault goes through here, so this is the one hook Spotlight
        // needs — no separate call at each save site to forget.
        SpotlightIndex.sync(items)
    }

    /// A Spotlight result hands back the identifier it was indexed under, and nothing else.
    func item(id: String) -> ClipboardEntry? { items.first { $0.id.uuidString == id } }

    private static func load() -> [ClipboardEntry] {
        guard let data = try? Data(contentsOf: indexFile),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.compactMap { row in
            if let text = row.text {
                return ClipboardEntry(id: row.id, kind: .text(text), date: row.date)
            }
            // A row whose file went missing (deleted by hand) is dropped rather than shown as a
            // vault item that copies nothing.
            guard let name = row.file, let uti = row.uti else { return nil }
            let url = dir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return ClipboardEntry(id: row.id,
                                  kind: .image(width: row.width ?? 0, height: row.height ?? 0, uti: uti),
                                  date: row.date, thumbnail: thumbnail(at: url), fileURL: url)
        }
    }

    private static func copyIntoVault(_ source: URL) -> URL? {
        let ext = source.pathExtension.isEmpty ? "dat" : source.pathExtension
        let destination = dir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        guard let data = try? Data(contentsOf: source), (try? data.write(to: destination)) != nil
        else { return nil }
        return destination
    }

    /// Same trick as the history's ingest — ImageIO decodes straight to the thumbnail size, so a
    /// vault of screenshots costs a few kilobytes of RAM rather than a few hundred megabytes.
    static func thumbnail(at url: URL, maxPixels: Int = 160) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { NSImage(cgImage: $0, size: .zero) }
    }
}

// MARK: - Menu bar drop target

/// Makes the menu-bar icon itself a drop target for the Vault: drag a row out of the history
/// popover — or a file out of Finder, or a selection out of any app — onto the icon and it is
/// kept. There is nowhere else on screen that is always visible and always in the same place,
/// which is exactly what a drag needs.
///
/// A transparent view sitting on the button rather than a subclass of it: `NSStatusItem` builds
/// its own `NSStatusBarButton` and there is no hook to hand it a different class, so drag
/// registration has to ride on top of the one it made.
final class ClipboardDropView: NSView {
    /// Called after something lands, so the icon can acknowledge it.
    var onSave: (() -> Void)?
    /// True while a droppable drag is over the icon. The icon is the only affordance there is —
    /// a menu bar has no room for a drop zone and `toolTip` is never shown during a drag — so the
    /// item itself has to say "let go here".
    var onHover: ((Bool) -> Void)?

    private static let accepted: [NSPasteboard.PasteboardType] =
        [.fileURL, .string, .png, .tiff]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(Self.accepted)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The click still belongs to the button underneath — this view only exists for drags.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var button: NSStatusBarButton? { superview as? NSStatusBarButton }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.availableType(from: Self.accepted) != nil else { return [] }
        button?.highlight(true)
        onHover?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        button?.highlight(false)
        onHover?(false)
    }

    /// Runs whether the drop was accepted or refused, and always after `performDragOperation` —
    /// the one place guaranteed to run, so the label can't get stuck on. The saved-confirmation
    /// is raised from here rather than from the drop itself, because otherwise this would wipe it
    /// half a frame later.
    override func draggingEnded(_ sender: NSDraggingInfo) {
        button?.highlight(false)
        if saved { saved = false; onSave?() } else { onHover?(false) }
    }

    private var saved = false

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        button?.highlight(false)
        let pasteboard = sender.draggingPasteboard

        // Files first: a drag out of Finder also carries a string (the path), and the file is the
        // more useful of the two readings.
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            urls.forEach { ClipboardVault.shared.saveFile(at: $0) }
        } else if let type = [NSPasteboard.PasteboardType.png, .tiff]
                    .first(where: { pasteboard.data(forType: $0) != nil }),
                  let data = pasteboard.data(forType: type) {
            ClipboardVault.shared.saveImageData(data, uti: type.rawValue)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            ClipboardVault.shared.saveText(text)
        } else {
            return false
        }
        saved = true
        return true
    }
}

// MARK: - Search

/// The tabs across the search panel. `vault` reads from a different list than the other three,
/// which is why it lives in the same enum rather than being a separate toggle — one selection,
/// one source of truth for what the list is showing.
enum ClipboardCategory: String, CaseIterable, Identifiable {
    case all, text, images, vault

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:    return "All"
        case .text:   return "Text"
        case .images: return "Images"
        case .vault:  return "Vault"
        }
    }

    var symbol: String {
        switch self {
        case .all:    return "square.grid.2x2"
        case .text:   return "textformat"
        case .images: return "photo"
        case .vault:  return "lock.fill"
        }
    }
}

enum ClipboardSearch {
    /// Pure, so the self-test can reach it: category first (cheap `switch`), then a
    /// case-insensitive, diacritic-insensitive substring match on what the row actually shows.
    /// Images match on their "Image · 1024 × 768" summary, which is the only text they have.
    static func filter(_ entries: [ClipboardEntry], query: String,
                       category: ClipboardCategory) -> [ClipboardEntry] {
        let matchesCategory = entries.filter { entry in
            switch (category, entry.kind) {
            case (.all, _), (.vault, _):   return true
            case (.text, .text):           return true
            case (.images, .image):        return true
            default:                       return false
            }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return matchesCategory }
        return matchesCategory.filter {
            $0.summary.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
