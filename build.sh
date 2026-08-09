#!/bin/bash
set -e
cd "$(dirname "$0")"
APP=Clipbin.app
VERSION=${VERSION:-1.0}
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Every .swift under Sources/, so a new file in any folder builds without editing this.
SRC=$(find Sources -name "*.swift" | sort)
# swiftc otherwise pins minos to the *host* OS, so the plist's 14.0 would be a lie
# and the app would refuse to launch on Sonoma. Universal so both Macs get it.
MIN=${MIN:-14.0}
# DEBUG=1 ./build.sh — unoptimized, with symbols, and only for the Mac doing the building. The
# release build is a universal binary through -O twice, which is most of its wall clock; a debug
# build is for the look-at-it loop, where waiting on an optimizer for an architecture this Mac
# cannot even run is time spent for nothing.
if [ -n "$DEBUG" ]; then
  ARCHS=$(uname -m)
  OPT="-Onone -g"
else
  ARCHS="x86_64 arm64"
  OPT="-O"
fi
pids=()
for arch in $ARCHS; do
  swiftc $OPT -target "$arch-apple-macos$MIN" $SRC -o "/tmp/Clipbin-$arch" &
  pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done   # set -e alone won't catch a failed background job
# lipo refuses a single-slice "universal" binary, so one architecture is just a copy.
if [ "$ARCHS" = "x86_64 arm64" ]; then
  lipo -create /tmp/Clipbin-x86_64 /tmp/Clipbin-arm64 -output "$APP/Contents/MacOS/Clipbin"
else
  cp "/tmp/Clipbin-$ARCHS" "$APP/Contents/MacOS/Clipbin"
fi
rm -f /tmp/Clipbin-x86_64 /tmp/Clipbin-arm64
# Clipbin.icns comes from make-icon.py; regenerate it there, not by hand. Absent, the bundle gets
# Finder's generic app icon rather than failing to launch, so the icon stays optional.
ICON=""
if [ -f Clipbin.icns ]; then
  cp Clipbin.icns "$APP/Contents/Resources/Clipbin.icns"
  ICON="  <key>CFBundleIconFile</key><string>Clipbin</string>"
fi
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Clipbin</string>
  <key>CFBundleIdentifier</key><string>com.conceptmatelabs.clipbin</string>
  <key>CFBundleExecutable</key><string>Clipbin</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
$ICON
  <key>NSHumanReadableCopyright</key><string>Clipbin</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
EOF
# Ad-hoc ("-") is enough to launch here, but any other Mac quarantines it and Gatekeeper reports
# "damaged". Set SIGN_ID to a "Developer ID Application: ..." identity to sign for real — that plus
# notarization is the only thing that makes it open cleanly elsewhere.
# --deep is deprecated and signs nested code wrong; sign the bundle directly.
SIGN_ID=${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | grep -m1 'Apple Development' | awk '{print $2}')}
SIGN_ID=${SIGN_ID:--}
if [ "$SIGN_ID" = "-" ]; then
  codesign --force -s - "$APP"
elif [ "${#SIGN_ID}" = 40 ]; then
  # A local development certificate: no hardened runtime and no timestamp, both of which are
  # release-only and the timestamp needs the network.
  codesign --force -s "$SIGN_ID" "$APP"
else
  codesign --force --options runtime --timestamp -s "$SIGN_ID" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
fi
# Finder caches icons per inode; touching the bundle makes a rebuilt icon actually show up.
touch "$APP"
echo "built $PWD/$APP"
# ZIP=1 ./build.sh — the artifact a Homebrew cask downloads. ditto, not zip(1), because only ditto
# preserves the symlinks and extended attributes a signature is computed over.
if [ -n "$ZIP" ]; then
  ZIPNAME="Clipbin-$VERSION.zip"
  rm -f "$ZIPNAME"
  ditto -c -k --keepParent "$APP" "$ZIPNAME"
  echo "packaged $PWD/$ZIPNAME"
  echo "sha256   $(shasum -a 256 "$ZIPNAME" | awk '{print $1}')   <- paste into Casks/clipbin.rb"
fi
