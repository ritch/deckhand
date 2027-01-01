#!/bin/bash
# Builds dist/Deckhand.zip for Apple silicon and Intel Macs. Upload it to a GitHub release under that name.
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
codesign --force --sign - "$app"
ditto -c -k --keepParent "$app" dist/Deckhand.zip
echo "Built $PWD/dist/Deckhand.zip"
