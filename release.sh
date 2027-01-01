#!/bin/bash
# Builds dist/Deckhand.zip (for install.sh) and dist/Deckhand.dmg (drag to install), for Apple silicon and Intel.
# Without these, the app is ad-hoc signed and macOS blocks the disk image's app when it is downloaded in a browser:
#   SIGN_IDENTITY   "Developer ID Application: Name (TEAMID)"
#   NOTARY_PROFILE  a profile saved with: xcrun notarytool store-credentials
set -euo pipefail
cd "$(dirname "$0")"
pids=()
for arch in arm64 x86_64; do
  swift build -c release --product Deckhand --triple "$arch-apple-macosx14.0" --scratch-path ".build/release-$arch" &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
rm -rf dist
app=dist/Deckhand.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
lipo -create .build/release-{arm64,x86_64}/release/Deckhand -output "$app/Contents/MacOS/Deckhand"
# Drops debug symbols, which contain the paths of the machine that built it.
strip -S -x "$app/Contents/MacOS/Deckhand"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
  ditto -c -k --keepParent "$app" dist/notarize.zip
  xcrun notarytool submit dist/notarize.zip --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  rm dist/notarize.zip
fi
ditto -c -k --keepParent "$app" dist/Deckhand.zip

mkdir dist/dmg
ditto "$app" dist/dmg/Deckhand.app
ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname Deckhand -srcfolder dist/dmg -format UDZO dist/Deckhand.dmg
rm -r dist/dmg
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --timestamp --sign "$SIGN_IDENTITY" dist/Deckhand.dmg; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit dist/Deckhand.dmg --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple dist/Deckhand.dmg
fi
echo "Built $PWD/dist/Deckhand.zip and Deckhand.dmg"
