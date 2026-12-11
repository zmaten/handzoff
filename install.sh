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
#   - offers to install what is missing (OpenCode, jq, jarkdown) and to connect
#     OpenCode to a model provider on a first install
#
# Env overrides: HANDZOFF_DEST (default ~/Applications), HANDZOFF_BIN (default
# ~/.local/bin), HANDZOFF_NO_APP=1 to install only the CLI,
# HANDZOFF_INSTALL_DEPS=yes|no to answer the install questions without asking
# (without a terminal the answer is no).
#
# A package that has built the app already (the Homebrew formula) names it in
# HANDZOFF_APP_BUNDLE, so nothing is compiled here, and names the CLI to link in
# HANDZOFF_CLI_TARGET, a path that stays the same across its upgrades.
set -euo pipefail
ROOT="${0:A:h}"
BIN="${HANDZOFF_BIN:-$HOME/.local/bin}"
DEST="${HANDZOFF_DEST:-$HOME/Applications}"
CONFIG_DIR="$HOME/.config/handzoff"
DATA_DIR="$HOME/.local/share/handzoff"

echo "== Handzoff install from $ROOT"

# the same places the engine looks in (OpenCode's installer uses ~/.opencode/bin)
export PATH="$HOME/.opencode/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
have() { command -v "$1" >/dev/null 2>&1 }
ask() { # $1=question; default yes
  case "${HANDZOFF_INSTALL_DEPS:-}" in yes|1) return 0 ;; no|0) return 1 ;; esac
  [[ -t 0 ]] || return 1
  local reply
  read -r "reply?$1 [Y/n] "
  [[ -z "$reply" || "$reply" == [yY]* ]]
}

if [[ "${HANDZOFF_NO_APP:-0}" != "1" && -z "${HANDZOFF_APP_BUNDLE:-}" ]] && ! xcode-select -p >/dev/null 2>&1; then
  echo "The Xcode Command Line Tools are needed to build the app; opening their installer."
  xcode-select --install 2>/dev/null || true
  echo "Run ./install.sh again when that installer has finished."
  exit 1
fi

typeset -a missing
if ! have opencode; then
  echo "OpenCode runs the agents and is not installed."
  if ask "Install OpenCode now (curl -fsSL https://opencode.ai/v2/install | bash)?"; then
    curl -fsSL https://opencode.ai/v2/install | bash || echo "warning: the OpenCode installer failed"
  fi
  have opencode || missing+=("opencode   curl -fsSL https://opencode.ai/v2/install | bash")
fi
if ! have jq; then
  if have brew && ask "jq is not installed. Install it with Homebrew?"; then brew install jq || true; fi
  have jq || missing+=("jq         brew install jq")
fi
if ! have jarkdown; then
  if { have pipx || have brew; } && ask "jarkdown (exports Jira tickets) is not installed. Install it with pipx?"; then
    { have pipx || brew install pipx; } && pipx install jarkdown || true
  fi
  have jarkdown || missing+=("jarkdown   pipx install jarkdown")
fi

mkdir -p "$BIN"
for name in handzoff hz; do
  ln -sfn "${HANDZOFF_CLI_TARGET:-$ROOT/engine/bin/handzoff}" "$BIN/$name"
  echo "linked $BIN/$name -> ${HANDZOFF_CLI_TARGET:-engine/bin/handzoff}"
done
case ":$PATH:" in *":$BIN:"*) ;; *) echo "note: $BIN is not on your PATH" ;; esac

mkdir -p "$CONFIG_DIR" "$DATA_DIR/state"
first_install=0
if [[ ! -f "$CONFIG_DIR/config.env" ]]; then
  first_install=1
  cp "$ROOT/engine/config.env.example" "$CONFIG_DIR/config.env"
  echo "created $CONFIG_DIR/config.env — set REPO_MAP and WORKSPACE_ROOT in it"
  if [[ ! -f "$CONFIG_DIR/credentials.env" ]]; then
    (umask 077; printf 'JIRA_DOMAIN=your-company.atlassian.net\nJIRA_EMAIL=\nJIRA_API_TOKEN=\n' >"$CONFIG_DIR/credentials.env")
    echo "created $CONFIG_DIR/credentials.env — fill in your Jira login, then run: handzoff check"
  fi
fi

# a first install has no model provider yet: connect one while we have a terminal
if (( first_install )) && have opencode && [[ -t 0 && "${HANDZOFF_INSTALL_DEPS:-}" != (no|0) ]]; then
  echo "OpenCode needs a model provider. For Claude pick \"Claude Agent\" (uses your"
  echo "Claude Code login) or \"Anthropic\" (API key); for OpenAI pick \"OpenAI\""
  echo "(ChatGPT sign-in or API key). See \"Connect a model\" in README.md."
  if ask "Connect a provider now (opencode auth login)?"; then
    opencode auth login || echo "note: run 'opencode auth login' later"
  fi
fi

if (( ${#missing} )); then
  echo "warning: still missing — agents cannot run until these are installed:"
  printf '  %s\n' "${missing[@]}"
fi

if [[ "${HANDZOFF_NO_APP:-0}" == "1" ]]; then echo "== done (CLI only)"; exit 0; fi

APP="${HANDZOFF_APP_BUNDLE:-$ROOT/app/Handzoff.app}"
if [[ -n "${HANDZOFF_APP_BUNDLE:-}" ]]; then
  [[ -d "$APP" ]] || { echo "error: no app at $APP"; exit 1; }
else
  # keep compiler warnings out of the install output; show the full log on failure
  BUILD_LOG=$(mktemp)
  if ! (cd "$ROOT/app" && ./build-app.sh) >"$BUILD_LOG" 2>&1 || ! grep -q '^built:' "$BUILD_LOG"; then
    cat "$BUILD_LOG"; echo "error: app build failed"; exit 1
  fi
  grep '^built:' "$BUILD_LOG"; rm -f "$BUILD_LOG"
fi
if pkill -x Handzoff 2>/dev/null; then echo "stopped running Handzoff"; sleep 1; fi
mkdir -p "$DEST"
rm -rf "$DEST/Handzoff.app"
cp -R "$APP" "$DEST/Handzoff.app"
xattr -dr com.apple.quarantine "$DEST/Handzoff.app" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$DEST/Handzoff.app" 2>/dev/null || true
echo "installed $DEST/Handzoff.app ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Handzoff.app/Contents/Info.plist"))"
if (( first_install )); then echo "no Jira set up yet? 'handzoff demo' shows the app on a made-up board"; fi

osascript -e 'tell application "System Events"
  if not (exists login item "Handzoff") then
    make login item at end with properties {path:"'"$DEST/Handzoff.app"'", hidden:true}
  end if
end tell' >/dev/null 2>&1 || echo "note: could not add the login item"

# `open` hands its own environment to the app, and the app to every agent it
# starts. Launch with a clean one, as a login item would: variables of the shell
# that ran the install must not follow the app around. A coding agent's session
# markers did, and its host then stopped the app as one of its own processes.
env -i HOME="$HOME" USER="${USER:-$(id -un)}" LOGNAME="${LOGNAME:-$(id -un)}" \
  PATH="/usr/bin:/bin:/usr/sbin:/sbin" open "$DEST/Handzoff.app"
echo "== done"
