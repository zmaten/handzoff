#!/usr/bin/env zsh
# Install or update Handzoff from this checkout (development machine).
#
#   - links the engine CLI into ~/.local/bin as `handzoff` and `hz`
#   - creates the config and data directories (never overwrites them)
#   - builds Handzoff.app and installs it into ~/Applications, as a login item
#
# There is deliberately no LaunchAgent: agents start on demand from the app,
# Raycast or the CLI.
#
# Env overrides: HANDZOFF_DEST (default ~/Applications), HANDZOFF_BIN (default
# ~/.local/bin), HANDZOFF_NO_APP=1 to install only the CLI.
set -euo pipefail
ROOT="${0:A:h}"
BIN="${HANDZOFF_BIN:-$HOME/.local/bin}"
DEST="${HANDZOFF_DEST:-$HOME/Applications}"
CONFIG_DIR="$HOME/.config/handzoff"
DATA_DIR="$HOME/.local/share/handzoff"

echo "== Handzoff install from $ROOT"

mkdir -p "$BIN"
for name in handzoff hz; do
  ln -sfn "$ROOT/engine/bin/handzoff" "$BIN/$name"
  echo "linked $BIN/$name -> engine/bin/handzoff"
done
case ":$PATH:" in *":$BIN:"*) ;; *) echo "note: $BIN is not on your PATH" ;; esac

mkdir -p "$CONFIG_DIR" "$DATA_DIR/state"
if [[ ! -f "$CONFIG_DIR/config.env" ]]; then
  cp "$ROOT/engine/config.env.example" "$CONFIG_DIR/config.env"
  echo "created $CONFIG_DIR/config.env — set REPO_MAP and WORKSPACE_ROOT in it"
  if [[ ! -f "$CONFIG_DIR/credentials.env" ]]; then
    (umask 077; printf 'JIRA_DOMAIN=your-company.atlassian.net\nJIRA_EMAIL=\nJIRA_API_TOKEN=\n' >"$CONFIG_DIR/credentials.env")
    echo "created $CONFIG_DIR/credentials.env — fill in your Jira login, then run: handzoff check"
  fi
fi

if [[ "${HANDZOFF_NO_APP:-0}" == "1" ]]; then echo "== done (CLI only)"; exit 0; fi

# keep compiler warnings out of the install output; show the full log on failure
BUILD_LOG=$(mktemp)
if ! (cd "$ROOT/app" && ./build-app.sh) >"$BUILD_LOG" 2>&1 || ! grep -q '^built:' "$BUILD_LOG"; then
  cat "$BUILD_LOG"; echo "error: app build failed"; exit 1
fi
grep '^built:' "$BUILD_LOG"; rm -f "$BUILD_LOG"
if pkill -x Handzoff 2>/dev/null; then echo "stopped running Handzoff"; sleep 1; fi
mkdir -p "$DEST"
rm -rf "$DEST/Handzoff.app"
cp -R "$ROOT/app/Handzoff.app" "$DEST/Handzoff.app"
xattr -dr com.apple.quarantine "$DEST/Handzoff.app" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$DEST/Handzoff.app" 2>/dev/null || true
echo "installed $DEST/Handzoff.app ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Handzoff.app/Contents/Info.plist"))"

osascript -e 'tell application "System Events"
  if not (exists login item "Handzoff") then
    make login item at end with properties {path:"'"$DEST/Handzoff.app"'", hidden:true}
  end if
end tell' >/dev/null 2>&1 || echo "note: could not add the login item"

open "$DEST/Handzoff.app"
echo "== done"
