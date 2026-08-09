import AppKit
import Foundation

/// Run with `Clipbin.app/Contents/MacOS/Clipbin --selftest`, or `./test.sh`.
/// Covers the pure logic only — the parts with a branch in them that would fail silently
/// on the desktop rather than loudly at build time.
enum SelfTest {
    private static var failures = 0

    private static func check(_ condition: Bool, _ what: String,
                              file: StaticString = #file, line: UInt = #line) {
        if condition {
            print("  ok   \(what)")
        } else {
            failures += 1
            print("  FAIL \(what)  (\(file):\(line))")
        }
    }

    static func run() -> Never {
        print("Clipbin self-test\n")

        print("ClipboardHistory.inserting")
        let now = Date()
        func text(_ s: String) -> ClipboardEntry { ClipboardEntry(kind: .text(s), date: now) }
        func summaries(_ entries: [ClipboardEntry]) -> [String] { entries.map { $0.summary } }

        let (one, ev1) = ClipboardHistory.inserting(text("a"), into: [], limit: 3)
        check(summaries(one) == ["a"], "first copy is the only entry")
        check(ev1.isEmpty, "nothing evicted under the limit")

        let (two, _) = ClipboardHistory.inserting(text("b"), into: one, limit: 3)
        check(summaries(two) == ["b", "a"], "newest copy goes on top")

        let (redo, _) = ClipboardHistory.inserting(text("a"), into: two, limit: 3)
        check(summaries(redo) == ["a", "b"], "re-copying an old entry moves it up, not a duplicate")

        var grown = redo
        var everEvicted = false
        for s in ["c", "d", "e"] {
            let (result, evicted) = ClipboardHistory.inserting(text(s), into: grown, limit: 3)
            grown = result
            everEvicted = everEvicted || !evicted.isEmpty
        }
        check(grown.count == 3, "history never grows past its limit")
        check(summaries(grown) == ["e", "d", "c"], "oldest entries fall off the end")
        check(everEvicted, "the entries dropped past the limit are reported for cleanup, not just discarded")

        let img = ClipboardEntry(kind: .image(width: 1024, height: 768, uti: "public.png"), date: now)
        check(img.summary == "Image · 1024 × 768", "image entries summarize as dimensions")
        let (withImage, _) = ClipboardHistory.inserting(img, into: [], limit: 3)
        let (reinserted, _) = ClipboardHistory.inserting(img, into: withImage, limit: 3)
        check(reinserted.count == 1, "re-copying the same image entry doesn't duplicate it")

        print("\nClipboardHistory.inserting — pinning")
        let plain = { (text: String) in ClipboardEntry(kind: .text(text), date: Date()) }
        let pinned = { (text: String) in
            ClipboardEntry(kind: .text(text), date: Date(), isPinned: true)
        }
        // Two entries, limit one: whichever is pinned is the one that survives.
        let keptPin = ClipboardHistory.inserting(plain("new"), into: [pinned("kept")], limit: 1)
        check(keptPin.entries.count == 2, "a pin does not count against the limit")
        check(keptPin.evicted.isEmpty, "and nothing is evicted to make room for the new copy")
        let dropped = ClipboardHistory.inserting(plain("new"), into: [plain("old")], limit: 1)
        check(dropped.evicted.count == 1, "an unpinned list still evicts at the limit")
        // The pin sits at the bottom, so a naive removeLast() would have taken it.
        let overPin = ClipboardHistory.inserting(
            plain("new"), into: [plain("middle"), pinned("bottom")], limit: 1)
        check(overPin.evicted.count == 1, "one unpinned entry still has to go")
        check(overPin.evicted.first.map { if case .text(let t) = $0.kind { return t == "middle" }
                                          return false } == true,
              "and it is the unpinned one above the pin, not the pin at the end of the list")
        check(overPin.entries.contains { if case .text(let t) = $0.kind { return t == "bottom" }
                                         return false },
              "the pin is still there afterwards")
        let allPinned = ClipboardHistory.inserting(
            pinned("new"), into: [pinned("a"), pinned("b")], limit: 1)
        check(allPinned.evicted.isEmpty,
              "a list of nothing but pins stops evicting rather than breaking one")
        check(allPinned.entries.count == 3, "so it grows past the limit instead")

        print("\nClipboardSearch.filter")
        let mixed = [text("Hello world"), text("café receipt"), img]
        check(summaries(ClipboardSearch.filter(mixed, query: "", category: .all)).count == 3,
              "an empty query in All shows everything")
        check(summaries(ClipboardSearch.filter(mixed, query: "", category: .text))
                == ["Hello world", "café receipt"], "the Text tab drops images")
        check(ClipboardSearch.filter(mixed, query: "", category: .images).count == 1,
              "the Images tab keeps only images")
        check(summaries(ClipboardSearch.filter(mixed, query: "WORLD", category: .all)) == ["Hello world"],
              "matching ignores case")
        check(summaries(ClipboardSearch.filter(mixed, query: "cafe", category: .all)) == ["café receipt"],
              "matching ignores accents, so an unaccented search still finds an accented copy")
        check(summaries(ClipboardSearch.filter(mixed, query: "1024", category: .all)) == ["Image · 1024 × 768"],
              "images are searchable by their dimensions")
        check(ClipboardSearch.filter(mixed, query: "  ", category: .all).count == 3,
              "a query of only spaces is not a search for a space")
        check(ClipboardSearch.filter(mixed, query: "nothing here", category: .all).isEmpty,
              "no match is an empty list, not everything")
        check(ClipboardSearch.filter(mixed, query: "", category: .vault).count == 3,
              "the Vault tab filters nothing itself — it is handed a different list")

        // A shortcut that doesn't survive its own round trip through UserDefaults is a binding
        // that silently resets on the next launch.
        print("\nShortcut storage")
        let recorded = Shortcut(keyCode: 9, modifiers: [.control, .shift], label: "V")
        check(recorded.display == "⌃⇧V", "modifiers read in Apple's order")
        check(Shortcut(stored: recorded.stored) == recorded, "a stored shortcut reads back identical")
        let spaced = Shortcut(keyCode: 49, modifiers: [.command, .option], label: "Page Down")
        check(Shortcut(stored: spaced.stored) == spaced, "a label with a space in it survives too")
        check(Shortcut(stored: "not a shortcut") == nil, "garbage decodes to nil rather than a default")
        check(Shortcut.label(forKeyCode: 49, characters: " ") == "Space",
              "named keys carry a name rather than what they type")
        check(Set(Hotkey.allCases.map(\.defaultsKey)).count == Hotkey.allCases.count,
              "every action stores under its own key")

        print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
