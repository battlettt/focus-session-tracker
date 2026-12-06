#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$SCRIPT_DIR/FocusMenuBar.swift"
PLIST="$SCRIPT_DIR/Info.plist"
BUILD_DIR="$SCRIPT_DIR/build"
APP_NAME="Focus Session Tracker.app"
APP_BUNDLE="$BUILD_DIR/$APP_NAME"
BIN_ONLY=0
OUT_PATH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bin-only)
      BIN_ONLY=1
      shift
      ;;
    --out)
      OUT_PATH="${2:-}"
      shift 2
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./macos/build.sh [--bin-only] [--out PATH]

Builds the native macOS Menu Bar app for Focus Session Tracker.
By default creates macos/build/Focus Session Tracker.app.
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc not found. Install Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi

if [[ "$BIN_ONLY" -eq 1 ]]; then
  TARGET="${OUT_PATH:-$BUILD_DIR/FocusMenuBar}"
  mkdir -p "$(dirname "$TARGET")"
  swiftc -O -warnings-as-errors -framework AppKit -framework Foundation "$SRC" -o "$TARGET"
  echo "Built binary: $TARGET"
  exit 0
fi

TARGET_BUNDLE="${OUT_PATH:-$APP_BUNDLE}"
MACOS_DIR="$TARGET_BUNDLE/Contents/MacOS"
mkdir -p "$MACOS_DIR"

swiftc -O -warnings-as-errors -framework AppKit -framework Foundation "$SRC" -o "$MACOS_DIR/FocusMenuBar"
cp "$PLIST" "$TARGET_BUNDLE/Contents/Info.plist"

echo "Built app bundle: $TARGET_BUNDLE"
echo "Run with: open \"$TARGET_BUNDLE\""
