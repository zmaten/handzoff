#!/usr/bin/env bash
# Installs or UPDATES Handzoff on this machine.
#
# Guarantees:
#   - user data lives OUTSIDE the .app (UserDefaults, ~/.config/handzoff, ~/.local/share/handzoff), so an
#     update replaces only the binary — never the data
#   - everything replaced is backed up first (timestamped folder)
#   - ad-hoc signed local builds: quarantine stripped so Gatekeeper doesn't block
#
# Env overrides:
#   HANDZOFF_DEST     install location   (default ~/Applications)
#   HANDZOFF_HOME     engine data location (default ~/.local/share/handzoff)
set -euo pipefail

APP_NAME="Handzoff.app"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$SRC_DIR/$APP_NAME"
[[ -d "$APP_SRC" ]] || { echo "error: $APP_NAME not found next to install.sh"; exit 1; }

DEST="${HANDZOFF_DEST:-$HOME/Applications}"
DATA_DIR="${HANDZOFF_HOME:-$HOME/.local/share/handzoff}"
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$HOME/Handzoff-backup-$STAMP"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_SRC/Contents/Info.plist" 2>/dev/null || echo '?')
echo "== Handzoff $VERSION: install/update =="

mkdir -p "$BACKUP"

# 1. stop the running instance
if pkill -x Handzoff 2>/dev/null; then echo "stopped running instance"; sleep 1; fi

# 2. backup everything we are about to touch
if [[ -d "$DEST/$APP_NAME" ]]; then
  cp -R "$DEST/$APP_NAME" "$BACKUP/app-previous" && echo "backed up old app -> $BACKUP/app-previous"
fi
for item in \
    "$DATA_DIR/state" \
    "$HOME/.config/handzoff/config.env" \
    "$HOME/Library/Preferences/dev.kain.handzoff.plist"; do
  if [[ -e "$item" ]]; then
    mkdir -p "$BACKUP$(dirname "$item")"
    cp -R "$item" "$BACKUP$item" && echo "backed up $item"
  fi
done

# 3. install the new bundle
mkdir -p "$DEST"
rm -rf "$DEST/$APP_NAME"
cp -R "$APP_SRC" "$DEST/$APP_NAME"
xattr -dr com.apple.quarantine "$DEST/$APP_NAME" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/$APP_NAME/Contents/Info.plist" | xargs -I{} echo "installed version {}"

# 4. launch + keep it in login items (idempotent)
open "$DEST/$APP_NAME"
osascript -e 'tell application "System Events"
  if not (exists login item "Handzoff") then
    make login item at end with properties {path:"'"$DEST/$APP_NAME"'", hidden:true}
  end if
end tell' >/dev/null 2>&1 || true

echo "== done =="
echo "install : $DEST/$APP_NAME"
echo "backup  : $BACKUP (keep until satisfied, then delete)"
