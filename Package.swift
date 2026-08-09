// swift-tools-version:5.9
// Exists so `open Package.swift` gives you the project in Xcode — indexing, jump-to-definition and
// a debugger. Shipping still goes through ./build.sh, which is what makes the .app bundle
// (Info.plist, LSUIElement, universal binary). Running the SPM scheme gives a bare executable:
// fine for debugging, not what you hand to anyone.
//
// The layout under Sources/ is the architecture: Clipboard is the model — pasteboard polling,
// the Vault, the search filter and the shortcut type, all AppKit-only and independently testable.
// UI is every SwiftUI surface. App is the process: the menu-bar item, the hotkey registration and
// the window plumbing. Diagnostics is the `--selftest` harness. Dependencies point one way,
// App → UI → Clipboard, so nothing in the model knows a view exists.
//
// SwiftPM walks the tree, so adding a file to a folder is the only step — this list never needs
// touching again.
import PackageDescription

let package = Package(
    name: "Clipbin",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Clipbin",
            path: "Sources"
        )
    ]
)
