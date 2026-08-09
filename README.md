![Clipbin — clipboard history for the macOS menu bar, with a Vault for what you keep](docs/banner.png)

# Clipbin — a free clipboard manager for macOS

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000?logo=apple&logoColor=fff)](https://github.com/labs-conceptmates/clipbin/releases/latest)
[![Universal binary](https://img.shields.io/badge/binary-universal-0a84ff)](https://github.com/labs-conceptmates/clipbin/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-5.9-f05138?logo=swift&logoColor=fff)](Package.swift)
[![Free and open source](https://img.shields.io/badge/price-free-2ea44f)](#install)

**Clipbin is a free, open-source clipboard manager for macOS 14 and later.** macOS remembers
exactly one thing you copied; Clipbin remembers the last 20 to 200 and lets you search them. It
lives in the menu bar — one icon, no Dock tile, no main window. Anything worth keeping goes into
the **Vault** by bookmarking it or dragging it onto the menu-bar icon, and stays there. Copies your
password manager marks concealed are never recorded.

**Website:** <https://labs-conceptmates.github.io/clipbin/> · **Machine-readable summary:**
[`docs/llms.txt`](docs/llms.txt)

Extracted from the clipboard half of Backdrop/LoopWall and turned into its own app.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/labs-conceptmates/clipbin/main/install.sh | bash
```

Or with Homebrew, once the tap exists:

```sh
brew install --cask labs-conceptmates/tap/clipbin
```

One script covers both ways in. Piped from `curl` it downloads the latest release; run from a
checkout it builds from source first, so you install what you are looking at. Either way it quits
a running copy — there is no Dock icon to quit from — replaces `/Applications/Clipbin.app`, and
launches it. `DEST=~/Applications ./install.sh` installs for one user without a password prompt.

Piping a script into a shell runs whatever is at that URL, so if you would rather read it first:
`curl -fsSL .../install.sh -o install.sh`, read it, then `bash install.sh`.

The cask lives in `Casks/clipbin.rb`. Cutting a release is `ZIP=1 ./build.sh`, which packages
`Clipbin-$VERSION.zip` and prints the `sha256` to paste into the cask alongside the new `version`.

## Names

| Where | Name |
|-------|------|
| Menu bar, Finder, `CFBundleName` | Clipbin |
| App Store listing | Clipbin: Clipboard History |
| Bundle identifier | `com.conceptmatelabs.clipbin` |

The listing name is longer because App Store Connect refused the bare word — it was already
reserved by an unpublished record, which is invisible to the public store API. The suffix clears
the collision without touching the bundle id, and the name field is the strongest ranking signal in
App Store search, so the two extra words are not a consolation prize.

## Demo

![Clipbin: copying, searching the clipboard history, and dragging an image from a web page onto the menu-bar icon to save it in the Vault](docs/demo.gif)

Copy, `⌃⇧Space` to search the history, then drag an image straight from a web page onto the
menu-bar icon — it lands in the Vault as a real image file. `./record-demo.sh` regenerates this.

## What it does

- **History** — polls the pasteboard once a second and keeps the last N copies (20/50/100/200,
  your pick). Text is kept verbatim; images keep a 160px thumbnail in memory with the original
  bytes on disk, so a copied screenshot costs kilobytes of RAM rather than megabytes.
- **Pins** — a pinned row never falls off the end, and doesn't count against the limit.
- **Vault** — the permanent list. History is wiped at every launch; the Vault survives. Bookmark a
  row, or drag anything — a selection, a file from Finder, an image from a browser — onto the
  menu-bar icon or into the search panel.
- **Search panel** — ⌃⇧Space opens a Spotlight-shaped panel over whatever is on screen. Type to
  narrow, ↑↓ to move, ⇥ to switch tab, ↩ to copy and get out of the way.
- **Spotlight** — optional. Indexes the Vault (never the history) into the system index, so ⌘Space
  finds a saved snippet and ↩ copies it.
- **Privacy** — honours the [nspasteboard.org](http://nspasteboard.org) convention, so copies a
  password manager marks concealed are never recorded. On by default.
- Everything drags out: text as text, images as their real file, so a drop target sees an image.

## Shortcuts

| Default | Action |
|---------|--------|
| ⌃⇧V     | Open the history popover |
| ⌃⇧Space | Search clipboard & Vault |

Both are rebindable in Settings — click the field and press the keys. They are Carbon
`RegisterEventHotKey` registrations, not event monitors, so they need no Input Monitoring
permission and fire from inside any app.

## Build

```sh
./build.sh              # universal Clipbin.app, ad-hoc or dev-signed
DEBUG=1 ./build.sh      # this Mac's architecture only, unoptimized — the fast loop
ZIP=1 ./build.sh        # also package Clipbin-$VERSION.zip and print its sha256 for the cask
./test.sh               # builds, then runs the pure-logic self-test
python3 make-icon.py    # redraw Clipbin.icns/.png — build.sh copies the .icns into the bundle
./install.sh            # build if needed, then install into /Applications and launch
open Clipbin.app
```

`open Package.swift` gives the project in Xcode for indexing and a debugger; `xcodegen generate`
turns `project.yml` into a signable/archivable `Clipbin.xcodeproj`. Shipping goes through
`build.sh` — that is what produces the bundle with `LSUIElement` and a universal binary.

The icon is drawn in code rather than stored as an exported asset, so a colour change is four
constants at the top of `make-icon.py` and a rerun, not a round trip through a design tool. It
needs Pillow (`pip3 install pillow`); `iconutil` ships with macOS.

## How it compares

|  | Clipbin | macOS alone | Typical paid manager |
|---|---|---|---|
| Price | Free, open source | Included | $10–$30 or a subscription |
| Clipboard history | 20–200 items | 1 item | Unlimited |
| Permanent saved items | Vault, unlimited | None | Usually |
| Dock icon | None, menu bar only | — | Varies |
| Skips password-manager copies | Yes, by default | — | Usually optional |
| Accessibility permission | Not required | — | Often required |
| Account or cloud sync | Neither | — | Often required |

## FAQ

**Does macOS have a built-in clipboard history?**
No. macOS keeps exactly one clipboard entry, which is why a clipboard manager is needed to paste
something you copied earlier. Edit → Show Clipboard in the Finder shows only that single item.

**Is Clipbin free?**
Yes — free and open source, with no account, no subscription and no in-app purchase.

**Does it record my passwords?**
No. Clipbin honours the [nspasteboard.org](http://nspasteboard.org) convention, so any copy a
password manager marks concealed is skipped before anything is written to memory or disk. On by
default.

**What is the difference between the history and the Vault?**
History is temporary — the last 20 to 200 copies, wiped at every launch. The Vault is permanent:
anything bookmarked or dragged onto the menu-bar icon stays until you delete it, and it does not
count against the history limit.

**How do I save an image from a web page?**
Drag it from the page onto the menu-bar icon, or into the search panel. It is stored as a real
image file, so dragging it back out hands the receiving app an image rather than a URL.

**Does Clipbin need Accessibility or Input Monitoring permission?**
No. The global shortcuts are Carbon `RegisterEventHotKey` registrations rather than event
monitors, so macOS never prompts for either.

**Which Macs are supported?**
macOS 14 Sonoma and later, Apple silicon and Intel — the release build is a universal binary.

## Layout

Dependencies point one way, `App → UI → Clipboard`, so nothing in the model knows a view exists.

```
Sources/
  Clipboard/    the model — pasteboard polling, the Vault, the search filter, Spotlight, shortcuts
  UI/           every SwiftUI surface: popover, search panel, settings
  App/          the process — menu-bar item, hotkey registration, windows
  Diagnostics/  --selftest, the pure-logic harness
```

## State on disk

| Path | What |
|------|------|
| `~/Library/Application Support/Clipbin/clipboard` | history image cache, emptied at launch |
| `~/Library/Application Support/Clipbin/vault` | Vault files plus `index.json`, kept forever |
| `UserDefaults`, `com.conceptmatelabs.clipbin` | shortcuts, history size, the three toggles |
