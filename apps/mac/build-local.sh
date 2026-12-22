#!/usr/bin/env bash
# Build the release app on a Mac with only the Command Line Tools, no Xcode.
#
# project.yml is still the real project, and CI still builds it with Xcode.
# This compiles the same sources with SwiftPM and puts the bundle together by
# hand. Two things differ in the copy that is compiled: the images are loose
# files rather than an asset catalog, so they are looked up as files, and the
# #Preview blocks, whose macro ships with Xcode, are left out.
#
#   ./build-local.sh            -> .build-local/<the app>.app
set -euo pipefail
cd "$(dirname "$0")"

pin() { grep -A12 "^  $1:" project.yml | sed -n 's/.*exactVersion: //p' | head -1; }
# the release build's settings, as xcode reads them from project.yml.
setting() { sed -n "s/^        $1: //p" project.yml | head -1; }

NAME="$(setting PRODUCT_NAME)"
MODULE="$(setting PRODUCT_MODULE_NAME)"
BUNDLE_ID="$(setting PRODUCT_BUNDLE_IDENTIFIER)"
ICON="art/$MODULE.icns"
OUT="$PWD/.build-local"
PKG="$OUT/package"
APP="$OUT/$NAME.app"
SIGNING="${MUNINN_SIGNING_DIR:-$HOME/.muninn-signing}"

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
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "$MODULE",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "$(pin FluidAudio)", traits: ["Diarizer"]),
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "$(pin WhisperKit)"),
    ],
    targets: [
        .executableTarget(
            name: "$MODULE",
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
# no keychain: swiftpm otherwise asks it for github credentials before
# fetching a release artifact, which is a prompt nobody is there to answer.
swift build --package-path "$PKG" -c release --product "$MODULE" --quiet --disable-keychain
BIN="$(swift build --package-path "$PKG" -c release --show-bin-path --disable-keychain)"

echo "▸ putting the app together"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/$MODULE" "$APP/Contents/MacOS/$NAME"
RES="$APP/Contents/Resources"
cp Sources/Resources/Sounds/*.wav Sources/Resources/Licenses/needle-LICENSE.txt "$RES/"
cp -R Sources/Resources/Fonts Sources/Resources/Voice "$RES/"
cp "$ICON" "$RES/AppIcon.icns"
SET=Sources/Assets.xcassets
cp "$SET/Badge.imageset/badge_512.png" "$RES/Badge.png"
cp "$SET/Badge.imageset/badge_1024.png" "$RES/Badge@2x.png"
cp "$SET/MenuBarBadge.imageset/menubar_18.png" "$RES/MenuBarBadge.png"
cp "$SET/MenuBarBadge.imageset/menubar_36.png" "$RES/MenuBarBadge@2x.png"

PLIST="$APP/Contents/Info.plist"
sed -e 's/$(DEVELOPMENT_LANGUAGE)/en/' \
    -e "s/\$(PRODUCT_NAME)/$NAME/" \
    -e "s/\$(EXECUTABLE_NAME)/$NAME/" \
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
  codesign --force --deep -s "$NAME Signing" "$APP"
  security list-keychains -d user -s "${SEARCHED[@]}"
  trap - EXIT
else
  echo "!! no certificate: signing ad-hoc, so macOS will ask for the microphone"
  echo "!! and accessibility again after every build. run ./signing-setup.sh once."
  codesign --force --deep -s - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "built: $APP"
