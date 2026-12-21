#!/usr/bin/env bash
# Build the release app on a Mac with only the Command Line Tools, no Xcode.
#
# project.yml is still the real project, and CI still builds it with Xcode.
# This compiles the same sources with SwiftPM and puts the bundle together by
# hand. Two things differ in the copy that is compiled: the images are loose
# files rather than an asset catalog, so they are looked up as files, and the
# #Preview blocks, whose macro ships with Xcode, are left out.
#
#   ./build-local.sh            -> .build-local/Andrew Dictate.app
set -euo pipefail
cd "$(dirname "$0")"

OUT="$PWD/.build-local"
PKG="$OUT/package"
APP="$OUT/Andrew Dictate.app"
BUNDLE_ID="gg.jass.dictate"
SIGNING="${ANDREW_SIGNING_DIR:-$HOME/.andrew-dictate-signing}"

pin() { grep -A12 "^  $1:" project.yml | sed -n 's/.*exactVersion: //p' | head -1; }

echo "▸ copying sources"
mkdir -p "$PKG"
rsync -a --delete --checksum --exclude Resources --exclude Assets.xcassets \
  --exclude Info.plist Sources/ "$PKG/Sources/"
rsync -a --delete Vendor/ "$PKG/Vendor/"
/usr/bin/python3 -I - "$PKG/Sources" <<'PY'
import pathlib, re, sys
for path in pathlib.Path(sys.argv[1]).rglob("*.swift"):
    text = path.read_text()
    kept = re.sub(r"^#Preview\b.*?^\}\n?", "", text, flags=re.M | re.S)
    kept = re.sub(r'\bImage\("(\w+)"\)', r'Image(nsImage: NSImage(named: "\1") ?? NSImage())', kept)
    if kept != text:
        path.write_text(kept)
PY
cat > "$PKG/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AndrewDictate",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "$(pin FluidAudio)"),
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "$(pin WhisperKit)"),
    ],
    targets: [
        .executableTarget(
            name: "AndrewDictate",
            dependencies: ["FluidAudio", "WhisperKit"],
            path: "Sources",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-strict-concurrency=complete", "-I", "$PKG/Vendor/Needle/include"]),
            ],
            linkerSettings: [.unsafeFlags(["-L$PKG/Vendor/Needle"])]
        )
    ]
)
SWIFT

echo "▸ building Release (the first one takes several minutes)"
swift build --package-path "$PKG" -c release --product AndrewDictate --quiet
BIN="$(swift build --package-path "$PKG" -c release --show-bin-path)"

echo "▸ putting the app together"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/AndrewDictate" "$APP/Contents/MacOS/Andrew Dictate"
RES="$APP/Contents/Resources"
cp Sources/Resources/Sounds/*.wav Sources/Resources/Licenses/needle-LICENSE.txt "$RES/"
cp -R Sources/Resources/Fonts Sources/Resources/Voice "$RES/"
cp art/AndrewDictate.icns "$RES/AppIcon.icns"
SET=Sources/Assets.xcassets
cp "$SET/Badge.imageset/badge_512.png" "$RES/Badge.png"
cp "$SET/Badge.imageset/badge_1024.png" "$RES/Badge@2x.png"
cp "$SET/MenuBarBadge.imageset/menubar_18.png" "$RES/MenuBarBadge.png"
cp "$SET/MenuBarBadge.imageset/menubar_36.png" "$RES/MenuBarBadge@2x.png"

PLIST="$APP/Contents/Info.plist"
sed -e 's/$(DEVELOPMENT_LANGUAGE)/en/' \
    -e 's/$(PRODUCT_NAME)/Andrew Dictate/' \
    -e 's/$(EXECUTABLE_NAME)/Andrew Dictate/' \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" Sources/Info.plist > "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$PLIST"
plutil -lint -s "$PLIST"

if [ -f "$SIGNING/signing.keychain-db" ]; then
  echo "▸ signing with your own certificate"
  security unlock-keychain -p "$(cat "$SIGNING/password")" "$SIGNING/signing.keychain-db"
  # codesign only finds a certificate in a keychain on the search list, so
  # this one joins the list for the signing and the list is put back after.
  SEARCHED=()
  while IFS= read -r line; do SEARCHED+=("$line"); done \
    < <(security list-keychains -d user | sed -E 's/^[[:space:]]*"(.*)"$/\1/')
  trap 'security list-keychains -d user -s "${SEARCHED[@]}"' EXIT
  security list-keychains -d user -s "${SEARCHED[@]}" "$SIGNING/signing.keychain-db"
  codesign --force --deep -s "Andrew Dictate Signing" "$APP"
  security list-keychains -d user -s "${SEARCHED[@]}"
  trap - EXIT
else
  echo "!! no certificate: signing ad-hoc, so macOS will ask for the microphone"
  echo "!! and accessibility again after every build. run ./signing-setup.sh once."
  codesign --force --deep -s - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "built: $APP"
