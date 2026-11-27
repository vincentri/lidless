#!/bin/bash
# Lidless installer / updater / uninstaller.
#   curl -fsSL https://github.com/vincentri/lidless/releases/latest/download/install.sh | bash
#   bash install.sh --uninstall
# Env:
#   LIDLESS_VERSION=v1.2.3   install a specific release (default: latest)
#   LIDLESS_ZIP=path         install a local build (skips download + checksum)
set -euo pipefail

REPO=vincentri/lidless
LABEL=io.github.vincentri.lidless
DAEMON_LABEL=$LABEL.helper
APP=/Applications/Lidless.app
HELPER=/Library/PrivilegedHelperTools/lidless-helper
DAEMON_PLIST=/Library/LaunchDaemons/$DAEMON_LABEL.plist
SOCKET=/var/run/lidless.sock
FROM_APP="${LIDLESS_FROM_APP:-}" # set by the app: don't kill/relaunch it, it handles that itself

die() { echo "lidless: $*" >&2; exit 1; }

TARGET_USER="${LIDLESS_USER:-${SUDO_USER:-$(id -un)}}"
[ "$TARGET_USER" != root ] || die "run as your normal user (it asks for sudo when needed)"
TARGET_UID=$(id -u "$TARGET_USER")
TARGET_HOME=$(dscl . -read "/Users/$TARGET_USER" NFSHomeDirectory | awk '{print $2}')
AGENT_PLIST=$TARGET_HOME/Library/LaunchAgents/$LABEL.plist

as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi }
as_user() { if [ "$(id -u)" = 0 ]; then sudo -u "$TARGET_USER" "$@"; else "$@"; fi }

stop_app() {
  [ -n "$FROM_APP" ] && return
  launchctl bootout "gui/$TARGET_UID/$LABEL" 2>/dev/null || true
  pkill -x Lidless 2>/dev/null || true
}

uninstall() {
  echo "Uninstalling Lidless (admin password may be requested)…"
  as_root launchctl bootout "system/$DAEMON_LABEL" 2>/dev/null || true
  as_root pmset -a disablesleep 0 # always leave the Mac able to sleep
  as_root rm -f "$HELPER" "$DAEMON_PLIST" "$SOCKET"
  as_user rm -f "$AGENT_PLIST"
  as_root rm -rf "$APP"
  stop_app
  echo "Lidless removed. Normal sleep restored."
}

install() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  if [ -n "${LIDLESS_ZIP:-}" ]; then
    cp "$LIDLESS_ZIP" "$tmp/Lidless.zip"
  else
    if [ -n "${LIDLESS_VERSION:-}" ]; then
      base="https://github.com/$REPO/releases/download/$LIDLESS_VERSION"
    else
      base="https://github.com/$REPO/releases/latest/download"
    fi
    echo "Downloading Lidless…"
    curl -fsSL -o "$tmp/Lidless.zip" "$base/Lidless.zip"
    curl -fsSL -o "$tmp/SHA256SUMS" "$base/SHA256SUMS"
    (cd "$tmp" && grep ' Lidless.zip$' SHA256SUMS | shasum -a 256 -c - >/dev/null) || die "checksum mismatch, aborting"
  fi

  ditto -x -k "$tmp/Lidless.zip" "$tmp/x"
  [ -x "$tmp/x/Lidless.app/Contents/MacOS/Lidless" ] || die "bad archive"

  echo "Installing (admin password may be requested)…"
  as_root launchctl bootout "system/$DAEMON_LABEL" 2>/dev/null || true
  stop_app
  as_root rm -rf "$APP"
  as_root ditto "$tmp/x/Lidless.app" "$APP"
  as_root xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

  # Root helper lives outside the app bundle, root-owned, so a user can't swap the binary.
  as_root install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
  as_root install -o root -g wheel -m 755 "$APP/Contents/Resources/lidless-helper" "$HELPER"
  cat > "$tmp/daemon.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$DAEMON_LABEL</string>
  <key>ProgramArguments</key><array><string>$HELPER</string><string>--uid</string><string>$TARGET_UID</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/lidless-helper.log</string>
  <key>StandardErrorPath</key><string>/var/log/lidless-helper.log</string>
</dict>
</plist>
EOF
  as_root install -o root -g wheel -m 644 "$tmp/daemon.plist" "$DAEMON_PLIST"
  as_root launchctl bootstrap system "$DAEMON_PLIST"

  # Launch at login on first install; updates keep the user's choice.
  if [ -z "$FROM_APP" ] && [ ! -f "$AGENT_PLIST" ]; then
    as_user mkdir -p "$(dirname "$AGENT_PLIST")"
    as_user tee "$AGENT_PLIST" >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/Lidless</string></array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF
  fi

  if [ -z "$FROM_APP" ]; then
    if [ "$(id -u)" = 0 ]; then launchctl asuser "$TARGET_UID" sudo -u "$TARGET_USER" open "$APP"; else open "$APP"; fi
  fi
  echo "Lidless installed. Look for the cup icon in the menu bar."
}

case "${1:-}" in
  --uninstall) uninstall ;;
  "") install ;;
  *) die "usage: install.sh [--uninstall]" ;;
esac
