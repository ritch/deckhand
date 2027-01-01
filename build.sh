#!/bin/bash
# Builds Deckhand.app next to this script. Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Deckhand
mkdir -p Deckhand.app/Contents/MacOS
cp Info.plist Deckhand.app/Contents/Info.plist
cp .build/release/Deckhand Deckhand.app/Contents/MacOS/Deckhand
codesign --force --sign - Deckhand.app
echo "Built $PWD/Deckhand.app"
