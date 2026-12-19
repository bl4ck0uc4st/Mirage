#!/usr/bin/env bash
# Builds Mirage.app from source.
#   ./build.sh            build into ./build/Mirage.app
#   ./build.sh --install  build, copy to /Applications and open it
#   ./build.sh --debug    unoptimised build (faster to compile)
set -euo pipefail

APP_NAME="Mirage"
ENGINE_NAME="Mirage Engine"
ENGINE_EXEC="MirageEngine"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="release"
INSTALL=0

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --debug) CONFIG="debug" ;;
    -h|--help)
      sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $arg (try --help)" >&2
      exit 1
      ;;
  esac
done

if ! command -v swift >/dev/null 2>&1; then
  echo "Swift isn't installed. Install the Xcode Command Line Tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

echo "==> Building $APP_NAME ($CONFIG)…"
swift build --package-path "$ROOT" -c "$CONFIG"
BIN_DIR="$(swift build --package-path "$ROOT" -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/$APP_NAME.app"
ENGINE_APP="$APP/Contents/Library/LoginItems/$ENGINE_NAME.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R "$ROOT/Resources/Blue Hour" "$APP/Contents/Resources/Blue Hour"

# Mirage Engine, the background player, is the same program in its own small bundle.
# It checks its bundle ID at launch and runs without the library window.
mkdir -p "$ENGINE_APP/Contents/MacOS" "$ENGINE_APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$ENGINE_APP/Contents/MacOS/$ENGINE_EXEC"
cp "$ROOT/Resources/Engine-Info.plist" "$ENGINE_APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$ENGINE_APP/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad hoc, for this Mac)"
codesign --force --sign - "$ENGINE_APP" >/dev/null
codesign --force --sign - "$APP" >/dev/null

if [[ "$INSTALL" -eq 1 ]]; then
  # Stop the old window app and background player so the new ones take over.
  for process in "$APP_NAME" "$ENGINE_EXEC"; do
    if pgrep -x "$process" >/dev/null 2>&1; then
      echo "==> Quitting the running $process"
      pkill -x "$process" || true
    fi
  done
  sleep 1

  DEST="/Applications/$APP_NAME.app"
  echo "==> Installing to $DEST"
  if ! { rm -rf "$DEST" && ditto "$APP" "$DEST"; } 2>/dev/null; then
    DEST="$HOME/Applications/$APP_NAME.app"
    echo "    /Applications isn't writable, using $DEST"
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
  fi

  # Make sure Finder's "Open With" menu knows about the new copy.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true

  open "$DEST"
  echo "==> Done. Mirage is open. Your wallpaper runs in Mirage Engine, so it keeps playing after you quit Mirage."
else
  echo "==> Built $APP"
  echo "    Open it with:  open \"$APP\""
  echo "    Or install it: ./build.sh --install"
fi
