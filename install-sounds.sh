#!/bin/bash
# Copyright (c) 2026 masada-tom
# One-shot setup for Claude Code Sound Bridge.
#
# Usage (from the cloned repo):
#   git clone https://github.com/masada-tom/claude-code-sounds-bridge.git
#   cd claude-code-sounds-bridge
#   bash install-sounds.sh
#
# Everything is installed to ~/.claude-sounds/ and ~/Applications/.
# To uninstall: bash ~/.claude-sounds/uninstall-sounds.sh
set -euo pipefail

# ── Resolve source directory (where the repo files live) ────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Configuration (project-scoped, no personal identifiers) ─
SOUNDS_DIR="$HOME/.claude-sounds"
BRIDGE_DIR="$SOUNDS_DIR/bridge"
TRASH="/tmp/.claude-sounds-trash"
NOTIFIER_APP="$HOME/Applications/ClaudeNotify.app"
NOTIFY_MSG_FILE="/tmp/.claude-notify-msg"
LAUNCHD_LABEL="dev.claude-code-sounds.watcher"
BUNDLE_ID="dev.claude-code-sounds.notify"
PLIST_DST="$HOME/Library/LaunchAgents/$LAUNCHD_LABEL.plist"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"

echo ""
echo "═══════════════════════════════════════════════════════"
echo "  Claude Code Sound Bridge — Setup"
echo "═══════════════════════════════════════════════════════"
echo ""

# ── 0. Cleanup previous install (safe for re-runs) ─────────
# Unregister and remove existing app
if [ -d "$NOTIFIER_APP" ] && [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -u "$NOTIFIER_APP" 2>/dev/null || true
fi
rm -rf "$NOTIFIER_APP"

# ── 1. Directories ──────────────────────────────────────────
mkdir -p "$SOUNDS_DIR" "$BRIDGE_DIR" "$TRASH" "$HOME/Applications" "$HOME/Library/LaunchAgents"
echo "  ✓ Directories created"

# ── 2. Copy assets from repo to ~/.claude-sounds/ ───────────
if [ -f "$SCRIPT_DIR/notify.aiff" ]; then
  if ! cmp -s "$SCRIPT_DIR/notify.aiff" "$SOUNDS_DIR/notify.aiff" 2>/dev/null; then
    cp -f "$SCRIPT_DIR/notify.aiff" "$SOUNDS_DIR/notify.aiff"
    echo "  ✓ notify.aiff installed"
  else
    echo "  ✓ notify.aiff up to date"
  fi
elif [ ! -f "$SOUNDS_DIR/notify.aiff" ]; then
  cp /System/Library/Sounds/Tink.aiff "$SOUNDS_DIR/notify.aiff"
  echo "  ✓ Default notify sound: Tink.aiff"
else
  echo "  ✓ notify.aiff exists (keeping)"
fi

if [ -f "$SCRIPT_DIR/victory.aiff" ]; then
  cp -f "$SCRIPT_DIR/victory.aiff" "$SOUNDS_DIR/victory.aiff"
  echo "  ✓ victory.aiff installed"
elif [ ! -f "$SOUNDS_DIR/victory.aiff" ]; then
  cp /System/Library/Sounds/Hero.aiff "$SOUNDS_DIR/victory.aiff"
  echo "  ✓ Default victory sound: Hero.aiff"
else
  echo "  ✓ victory.aiff exists (keeping)"
fi

if [ -f "$SCRIPT_DIR/claude-icon.png" ]; then
  cp -f "$SCRIPT_DIR/claude-icon.png" "$SOUNDS_DIR/claude-icon.png"
  echo "  ✓ claude-icon.png installed"
fi

# Copy install script for future re-runs from ~/.claude-sounds/
cp -f "${BASH_SOURCE[0]}" "$SOUNDS_DIR/install-sounds.sh" 2>/dev/null || true

# ── 3. ClaudeNotify.app ────────────────────────────────────
#
# Build order (each step matters, see Development History in README):
#   1. osacompile        → signed .app with generic icon
#   2. Info.plist        → CFBundleIdentifier, LSUIElement, CFBundleIconFile
#   3. Icon injection    → unique filename to bypass icon cache
#   4. Remove applet.icns→ no fallback to cached generic
#   5. codesign          → re-sign (edits broke signature → -67030)
#   6. xattr -cr         → remove quarantine/provenance
#   7. Cache flush       → iconservices + NotificationCenter + Dock
#   8. lsregister -f     → force Launch Services re-index
#
echo "  Building ClaudeNotify.app..."

# 3a. Compile AppleScript
APPLESCRIPT_SRC=$(mktemp /tmp/claude-notify-XXXX.applescript)
cat > "$APPLESCRIPT_SRC" << 'EOF'
on run
  set msgFile to "/tmp/.claude-notify-msg"
  set msg to "Task complete!"
  set ttl to "Claude Code"
  try
    set rawContent to read POSIX file msgFile as «class utf8»
    if rawContent ends with (character id 10) then
      set rawContent to text 1 thru -2 of rawContent
    end if
    set oldDelims to AppleScript's text item delimiters
    set AppleScript's text item delimiters to "|"
    set parts to text items of rawContent
    if (count of parts) > 0 then set msg to item 1 of parts
    if (count of parts) > 1 then set ttl to item 2 of parts
    set AppleScript's text item delimiters to oldDelims
  on error
    -- File missing or unreadable: use defaults
  end try
  display notification msg with title ttl
end run
EOF

osacompile -o "$NOTIFIER_APP" "$APPLESCRIPT_SRC"
rm -f "$APPLESCRIPT_SRC"
echo "  ✓ AppleScript compiled"

# 3b. Info.plist
PLIST_PATH="$NOTIFIER_APP/Contents/Info.plist"

/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PLIST_PATH" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string $BUNDLE_ID" "$PLIST_PATH"
/usr/libexec/PlistBuddy -c "Set :CFBundleName ClaudeNotify" "$PLIST_PATH" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleName string ClaudeNotify" "$PLIST_PATH"
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" "$PLIST_PATH" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :LSUIElement true" "$PLIST_PATH"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile claude-notify" "$PLIST_PATH"
/usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$PLIST_PATH" 2>/dev/null || true

echo "  ✓ Info.plist configured"

# 3c. Icon injection
ICON_SRC="$SOUNDS_DIR/claude-icon.png"
RESOURCES_DIR="$NOTIFIER_APP/Contents/Resources"
if [ -f "$ICON_SRC" ]; then
  ICONSET_TMP=$(mktemp -d)
  ICONSET_DIR="$ICONSET_TMP/claude.iconset"
  mkdir -p "$ICONSET_DIR"

  for size in 16 32 128 256 512; do
    sips -z $size $size "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null 2>&1
    double=$((size * 2))
    sips -z $double $double "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null 2>&1
  done

  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/claude-notify.icns"
  rm -rf "$ICONSET_TMP"
  rm -f "$RESOURCES_DIR/applet.icns"

  echo "  ✓ Claude icon injected (claude-notify.icns)"
else
  echo "  ⚠ claude-icon.png not found — using default icon"
fi

# 3d. Re-sign
codesign --force --deep --sign - "$NOTIFIER_APP" 2>/dev/null
echo "  ✓ App re-signed (ad-hoc)"

# 3e. Remove quarantine/provenance
xattr -cr "$NOTIFIER_APP" 2>/dev/null || true

# 3f. Flush caches and re-register
find /private/var/folders -name "com.apple.iconservices" -maxdepth 5 -exec rm -rf {} + 2>/dev/null || true
NC_DIR="$(getconf DARWIN_USER_DIR 2>/dev/null)com.apple.notificationcenter" 2>/dev/null || true
[ -d "$NC_DIR" ] && rm -rf "$NC_DIR" 2>/dev/null || true

killall NotificationCenter 2>/dev/null || true
killall Dock 2>/dev/null || true
sleep 2

if [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$NOTIFIER_APP" 2>/dev/null || true
fi
touch "$NOTIFIER_APP"

echo "  ✓ Caches flushed, Launch Services updated"
echo "  ✓ ClaudeNotify.app installed to ~/Applications/"

# 3g. Pre-register with Notification Center
printf '%s' "Sound Bridge installed|Claude Code" > "$NOTIFY_MSG_FILE"
open "$NOTIFIER_APP"
sleep 3
rm -f "$NOTIFY_MSG_FILE"
echo "  ✓ Registration notification sent"

# ── 4. Watcher script (generated) ──────────────────────────
cat > "$SOUNDS_DIR/watcher.sh" << WEOF
#!/bin/bash
# Claude Code Sound Bridge — macOS watcher (generated by install-sounds.sh).
# Polls bridge/ every second. Atomic mv prevents duplicate playback.
# Child processes are fully detached via subshell to prevent zombie accumulation.
# Started via LaunchAgent: $LAUNCHD_LABEL

BRIDGE_DIR="\$HOME/.claude-sounds/bridge"
SOUNDS_DIR="\$HOME/.claude-sounds"
NOTIFIER_APP="\$HOME/Applications/ClaudeNotify.app"
NOTIFY_MSG_FILE="/tmp/.claude-notify-msg"
TRASH="/tmp/.claude-sounds-trash"
mkdir -p "\$BRIDGE_DIR" "\$TRASH"

echo "[\$(date -u +%FT%TZ)] watcher started (pid \$\$)"

# Reap any zombie children every loop iteration
trap '' CHLD

while true; do
  for trigger in "\$BRIDGE_DIR"/*; do
    [ -f "\$trigger" ] || continue
    base=\$(basename "\$trigger")
    mv "\$trigger" "\$TRASH/\$base.\$\$" 2>/dev/null || continue
    echo "[\$(date -u +%FT%TZ)] trigger: \$base"
    case "\$base" in
      notify)
        ( afplay "\$SOUNDS_DIR/notify.aiff" >/dev/null 2>&1 & disown ) ;;
      stop)
        ( afplay "\$SOUNDS_DIR/victory.aiff" >/dev/null 2>&1 & disown )
        if [ -d "\$NOTIFIER_APP" ]; then
          printf '%s' "🚀 Task complete!|Claude Code" > "\$NOTIFY_MSG_FILE"
          ( open "\$NOTIFIER_APP" >/dev/null 2>&1 & disown )
        else
          ( osascript -e 'display notification "🚀 Task complete!" with title "Claude Code"' >/dev/null 2>&1 & disown )
        fi ;;
    esac
    rm -f "\$TRASH/\$base.\$\$"
  done
  # Reap any finished children to prevent zombie accumulation
  wait -n 2>/dev/null || true
  sleep 1
done
WEOF
chmod +x "$SOUNDS_DIR/watcher.sh"
echo "  ✓ watcher.sh generated"

# ── 5. Uninstall script (generated) ────────────────────────
cat > "$SOUNDS_DIR/uninstall-sounds.sh" << UEOF
#!/bin/bash
# Claude Code Sound Bridge — Uninstall (generated by install-sounds.sh).
set -euo pipefail

LAUNCHD_LABEL="$LAUNCHD_LABEL"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"

echo ""
echo "═══════════════════════════════════════════════════════"
echo "  Claude Code Sound Bridge — Uninstall"
echo "═══════════════════════════════════════════════════════"
echo ""

launchctl bootout gui/\$(id -u)/\$LAUNCHD_LABEL 2>/dev/null || true
pkill -f "claude-sounds.*watcher" 2>/dev/null || true
echo "  ✓ Watcher stopped"

if [ -x "\$LSREGISTER" ] && [ -d "\$HOME/Applications/ClaudeNotify.app" ]; then
  "\$LSREGISTER" -u "\$HOME/Applications/ClaudeNotify.app" 2>/dev/null || true
fi

rm -rf "\$HOME/Applications/ClaudeNotify.app"
rm -f "\$HOME/Library/LaunchAgents/\$LAUNCHD_LABEL.plist"
rm -f /tmp/.claude-notify-msg
rm -rf /tmp/.claude-sounds-trash
rm -rf "\$HOME/.claude-sounds"
echo "  ✓ All files removed"

echo ""
echo "  Done. Manual cleanup if using devcontainers:"
echo "    1. Remove bind mount from devcontainer.json"
echo "    2. Remove hooks from .claude/settings.json"
echo ""
echo "═══════════════════════════════════════════════════════"
echo ""
UEOF
chmod +x "$SOUNDS_DIR/uninstall-sounds.sh"
echo "  ✓ uninstall-sounds.sh generated"

# ── 6. LaunchAgent plist ────────────────────────────────────
cat > "$PLIST_DST" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LAUNCHD_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$SOUNDS_DIR/watcher.sh</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$SOUNDS_DIR/watcher.log</string>
  <key>StandardErrorPath</key>
  <string>$SOUNDS_DIR/watcher.log</string>
</dict>
</plist>
EOF
echo "  ✓ LaunchAgent plist installed"

# ── 7. Stop existing ────────────────────────────────────────
launchctl bootout gui/$(id -u)/$LAUNCHD_LABEL 2>/dev/null || true
pkill -f "claude-sounds.*watcher" 2>/dev/null || true
sleep 1

# ── 8. Start ────────────────────────────────────────────────
launchctl bootstrap gui/$(id -u) "$PLIST_DST"
echo "  ✓ Watcher started via launchd"

# ── 9. Verify ───────────────────────────────────────────────
sleep 1
if launchctl list 2>/dev/null | grep -q "$LAUNCHD_LABEL"; then
  echo "  ✓ LaunchAgent running"
else
  echo "  ✗ LaunchAgent not running — check: launchctl list | grep claude-code-sounds"
fi

# ── 10. Test ────────────────────────────────────────────────
echo ""
echo "  Testing sounds..."
touch "$BRIDGE_DIR/notify"
sleep 2
touch "$BRIDGE_DIR/stop"
sleep 3

echo ""
echo "═══════════════════════════════════════════════════════"
echo "  Setup complete."
echo ""
echo "  Sounds:     $SOUNDS_DIR/{notify,victory}.aiff"
echo "  App:        $NOTIFIER_APP"
echo "  Log:        $SOUNDS_DIR/watcher.log"
echo "  Uninstall:  bash $SOUNDS_DIR/uninstall-sounds.sh"
echo "  Re-install: bash $SOUNDS_DIR/install-sounds.sh"
echo ""
echo "  ⚠ First run: allow notifications in"
echo "    System Settings → Notifications → ClaudeNotify"
echo "═══════════════════════════════════════════════════════"
echo ""
