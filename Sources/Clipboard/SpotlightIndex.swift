import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Puts the Vault into the system Spotlight index, so ⌘Space finds a saved snippet the same way
/// it finds a file — and hitting ↩ on the result copies it, ready to paste.
///
/// Deliberately the Vault and not the history. Core Spotlight writes what it is given into the
/// system-wide index, which outlives this app and is readable by the OS' own search; a rolling
/// record of every copy belongs nowhere near it. The Vault is the list someone chose item by
/// item, which is the only list worth exporting — and it is still off until switched on.
enum SpotlightIndex {
    /// Everything indexed carries this, so the whole set can be dropped in one call when the
    /// setting is turned off.
    private static let domain = "vault"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "spotlightIndex") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "spotlightIndex") }
    }

    /// Delete-then-add the whole domain rather than diffing. The Vault is tens of rows, not
    /// thousands, and a diff would have to track what was indexed under which id across launches
    /// to be correct.
    // ponytail: full re-index per change. Diff it if a Vault ever gets big enough to notice.
    static func sync(_ items: [ClipboardEntry]) {
        guard enabled, CSSearchableIndex.isIndexingAvailable() else { return }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            guard !items.isEmpty else { return }
            index.indexSearchableItems(items.map(searchable))
        }
    }

    /// Turning the setting off has to take back what was already published — the system index
    /// outlives the app, so nothing goes away on its own.
    static func clear() {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain])
    }

    /// `Clipbin --spotlight-query <term>` — asks the system index what it actually holds for this
    /// app. The only way to check the indexing worked: CoreSpotlight hands an app its own items
    /// and nobody else's, so `mdfind` and a separate test binary both come back empty either way.
    static func probe(_ term: String) -> Never {
        guard CSSearchableIndex.isIndexingAvailable() else {
            print("indexing unavailable on this machine"); exit(1)
        }
        print("enabled: \(enabled)")
        var found: [CSSearchableItem] = []
        let escaped = term.replacingOccurrences(of: "\"", with: "")
        // `c` is case-insensitive, `d` diacritic-insensitive — the same match the in-app search does.
        let context = CSSearchQueryContext()
        context.fetchAttributes = ["title", "textContent", "contentCreationDate"]
        let query = CSSearchQuery(
            queryString: "title == \"*\(escaped)*\"cd || textContent == \"*\(escaped)*\"cd",
            queryContext: context)
        query.foundItemsHandler = { found.append(contentsOf: $0) }
        query.completionHandler = { error in
            if let error { print("query failed: \(error.localizedDescription)"); exit(1) }
            print("\(found.count) result(s) for “\(term)”")
            for item in found {
                print("  \(item.uniqueIdentifier)  \(item.attributeSet.title ?? "—")")
            }
            exit(found.isEmpty ? 1 : 0)
        }
        // A query that never calls back would otherwise hang the process forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { print("timed out"); exit(2) }
        query.start()
        RunLoop.main.run()
        exit(2)
    }

    private static func searchable(_ entry: ClipboardEntry) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.contentDescription = "Clipbin Vault"
        attributes.contentCreationDate = entry.date
        switch entry.kind {
        case .text(let text):
            // The title is one line — a pasted paragraph would otherwise push the result row to
            // the width of the screen. The full text stays searchable through `textContent`.
            attributes.title = String(text.prefix(120))
            attributes.textContent = text
        case .image(let width, let height, _):
            attributes.title = "Image · \(width) × \(height)"
            attributes.thumbnailURL = entry.fileURL
        }
        return CSSearchableItem(uniqueIdentifier: entry.id.uuidString,
                                domainIdentifier: domain, attributeSet: attributes)
    }
}
