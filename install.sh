#!/bin/bash
# Installs or updates Deckhand from the latest GitHub release.
# DECKHAND_DIR changes the folder. DECKHAND_NO_OPEN=1 skips opening the app.
set -euo pipefail

main() {
  local url="${DECKHAND_URL:-https://github.com/ritch/deckhand/releases/latest/download/Deckhand.zip}"
  [ "$(uname)" = Darwin ] || { echo "Deckhand needs a Mac." >&2; exit 1; }
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "Deckhand needs macOS 14 or later." >&2; exit 1; }

  local dir="${DECKHAND_DIR:-/Applications}"
  if [ -z "${DECKHAND_DIR:-}" ] && [ ! -w "$dir" ]; then dir="$HOME/Applications"; fi
  mkdir -p "$dir"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT

  echo "Downloading Deckhand..."
  curl -fsSL "$url" -o "$tmp/Deckhand.zip"
  ditto -x -k "$tmp/Deckhand.zip" "$tmp"
  codesign --verify --strict "$tmp/Deckhand.app"

  pkill -f "$dir/Deckhand.app/Contents/MacOS/Deckhand" || true
  rm -rf "$dir/Deckhand.app"
  ditto "$tmp/Deckhand.app" "$dir/Deckhand.app"
  echo "Installed $dir/Deckhand.app"
  if [ -z "${DECKHAND_NO_OPEN:-}" ]; then
    open "$dir/Deckhand.app"
    echo "Look for Deckhand in the menu bar."
  fi
}

main
