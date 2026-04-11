# Claude Code Sound Bridge

> Copyright (c) 2026 masada-tom

Plays custom sounds on macOS when Claude Code needs input (Notification) or finishes a task (Stop). Works across the
Docker isolation boundary via a filesystem trigger mechanism. Displays macOS notifications with the Claude logo.

## How It Works

```
┌─ Devcontainer (Linux) ─────────────────────────┐
│                                                │
│  Claude Code hooks:                            │
│  ├─ Notification → touch /sounds-bridge/notify │
│  └─ Stop         → touch /sounds-bridge/stop   │
│                                                │
│  /sounds-bridge/ = bind mount ───────────┐     │
└──────────────────────────────────────────┼─────┘
                                           │ Docker bind mount (virtiofs)
┌──────────────────────────────────────────▼─────┐
│  macOS Host                                    │
│                                                │
│  ~/.claude-sounds/bridge/  ← trigger files     │
│                                                │
│  watcher.sh (polling 1s via LaunchAgent):      │
│  ├─ notify detected → afplay notify.aiff       │
│  └─ stop detected   → afplay victory.aiff      │
│                        + open ClaudeNotify.app │
│                          (background agent,    │
│                           Claude icon notif.)  │
└────────────────────────────────────────────────┘
```

## Install

```bash
git clone https://github.com/masada-tom/claude-code-sounds-bridge.git
cd claude-code-sounds-bridge
bash install-sounds.sh
```

One command. The installer copies assets, builds the notifier app, starts the watcher, and tests everything. Allow
notifications when prompted (System Settings → Notifications → ClaudeNotify).

## Uninstall

```bash
bash ~/.claude-sounds/uninstall-sounds.sh
```

Generated during installation. Removes everything.

## Re-install / Update

```bash
bash ~/.claude-sounds/install-sounds.sh
```

The installer is also copied to `~/.claude-sounds/` for future re-runs without the repo.

## What Gets Installed

```
~/.claude-sounds/                    # Created by install-sounds.sh
├── claude-icon.png                  # Claude logo source
├── notify.aiff                      # "Input needed" sound
├── victory.aiff                     # "Task complete" sound
├── bridge/                          # Trigger dir (bind-mounted into container)
├── watcher.sh                       # Polling loop (generated)
├── watcher.log                      # LaunchAgent log
├── install-sounds.sh                # Re-run to update
└── uninstall-sounds.sh              # Clean removal (generated)

~/Applications/ClaudeNotify.app      # Background notifier (built during install)
~/Library/LaunchAgents/dev.claude-code-sounds.watcher.plist
```

## Repo Contents

```
claude-code-sounds-bridge/           # Source — nothing runs from here
├── install-sounds.sh                # Single entry point
├── claude-icon.png                  # 1024×1024 Claude logo
├── notify.aiff                      # Notification sound
├── victory.aiff                     # Victory sound
├── .gitignore
└── README.md
```

## Devcontainer Integration

### 1. Bind mount in `devcontainer.json`

```json
"source=${localEnv:HOME}/.claude-sounds/bridge,target=/sounds-bridge,type=bind"
```

### 2. Hooks in `.claude/settings.json`

```json
{
  "Notification": [
    {
      "hooks": [
        {
          "type": "command",
          "command": "touch /sounds-bridge/notify 2>/dev/null; printf '\\a' > /dev/tty 2>/dev/null || true"
        }
      ]
    }
  ],
  "Stop": [
    {
      "hooks": [
        {
          "type": "command",
          "command": "touch /sounds-bridge/stop 2>/dev/null; printf '\\a' > /dev/tty 2>/dev/null || true"
        }
      ]
    }
  ]
}
```

## Customizing Sounds

Replace `.aiff` files at any time — hot-swap, no restart needed.

```bash
cp ~/Downloads/my-ding.aiff ~/.claude-sounds/notify.aiff
cp ~/Downloads/my-fanfare.aiff ~/.claude-sounds/victory.aiff

# Browse macOS system sounds
ls /System/Library/Sounds/
```

## Changing the Notification Icon

```bash
cp ~/Downloads/my-icon.png ~/.claude-sounds/claude-icon.png
bash ~/.claude-sounds/install-sounds.sh
```

## Commands

```bash
# Status
launchctl list | grep claude-code-sounds

# Logs
tail -20 ~/.claude-sounds/watcher.log

# Restart watcher
launchctl bootout gui/$(id -u)/dev.claude-code-sounds.watcher 2>/dev/null || true
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.claude-code-sounds.watcher.plist

# Test manually
touch ~/.claude-sounds/bridge/notify
touch ~/.claude-sounds/bridge/stop
```

## Identifiers

All identifiers are project-scoped — no personal information is baked into generated artifacts.

| Artifact          | Identifier                                                    |
|-------------------|---------------------------------------------------------------|
| LaunchAgent label | `dev.claude-code-sounds.watcher`                              |
| LaunchAgent plist | `~/Library/LaunchAgents/dev.claude-code-sounds.watcher.plist` |
| App bundle ID     | `dev.claude-code-sounds.notify`                               |
| App location      | `~/Applications/ClaudeNotify.app`                             |
| Sounds & config   | `~/.claude-sounds/`                                           |
| Trigger bridge    | `~/.claude-sounds/bridge/`                                    |

The installer also cleans up legacy identifiers from pre-v1.0 installations.

## Design Decisions

| Decision                      | Why                                                                                                                  |
|-------------------------------|----------------------------------------------------------------------------------------------------------------------|
| Polling (not fswatch)         | fswatch generates 3-5 events per touch; launchd PATH excludes Homebrew; polling + atomic mv is simpler and race-free |
| `open` (not `osascript app`)  | `osascript path.app` runs inside osascript process — no PSN, no sender, silent drop                                  |
| `codesign` after mods         | osacompile signs the bundle; post-creation edits break it → error -67030                                             |
| `LSUIElement=true`            | Without it, the app bounces in Dock on every notification                                                            |
| `~/Applications/`             | macOS only grants notification permissions to apps there                                                             |
| Unique icon filename          | macOS caches icons by filename; `claude-notify.icns` (not `applet.icns`) bypasses stale cache                        |
| NC + iconservices flush       | Stale icon persists even after lsregister; only a full cache reset clears it                                         |
| Generated watcher & uninstall | Keeps the repo minimal; generated scripts contain resolved paths                                                     |
| Project-scoped identifiers    | No personal usernames in bundle IDs or launchd labels; clean for open source                                         |

## Development History

Getting a custom notification icon to work on macOS turned out to be a deep dive into undocumented macOS behavior. What
looked like a 10-minute task required 7 iterations and uncovered 5 distinct macOS quirks — none of which are documented
by Apple.

### The journey

**v0.0 — Baseline.** Sound bridge working: filesystem triggers, polling watcher, LaunchAgent. Notifications via
`osascript -e 'display notification ...'`. Works, but shows the generic Script Editor icon. Goal: replace it with the
Claude logo.

**v0.1 — First attempt: `osascript app`.** Built a `.app` bundle with `osacompile`, injected a custom `.icns`, called it
via `osascript ClaudeNotify.app "message"`. Result: no notification at all, no error, complete silence.

> **macOS quirk #1:** `osascript path/to/app` runs the embedded script *inside the osascript process*. The app is never
> truly launched — it never receives a PSN (Process Serial Number). macOS requires a valid PSN to route notifications.
> No
> PSN → `display notification` is silently dropped.

**Fix:** Switch from `osascript app` to `open app`. But `open` doesn't pass command-line arguments to AppleScript apps,
so we added file-based message passing via `/tmp/.claude-notify-msg` (format: `message|title`).

**v0.2 — `open` works, but still no notification.** The app launches and exits, but no notification banner appears.
System logs reveal: `MacOS error: -67030`.

> **macOS quirk #2:** `osacompile` signs the bundle at creation. Any post-creation modification — editing `Info.plist`,
> replacing `applet.icns` — invalidates the code signature. macOS then rejects the app with error `-67030` (
`errSecCSInfoPListFailed`), and silently refuses to deliver its notifications.

**Fix:** Add `codesign --force --deep --sign -` (ad-hoc re-signing) as the last step after all bundle modifications.

**v0.3 — Notifications work, but app not in Notification Center.** The notification fires, but `ClaudeNotify` doesn't
appear in System Settings → Notifications. Users can't manage its permissions.

> **macOS quirk #3:** macOS only registers apps for Notification Center if they live in `/Applications` or
`~/Applications`. An app in an arbitrary directory (like `~/.claude-sounds/`) is never added to the notification
> permission system. Its `display notification` calls may work initially but can be silently revoked at any time.

**Fix:** Move `ClaudeNotify.app` to `~/Applications/`.

**v0.4 — Notifications work, but the app bounces in the Dock.** Every time the watcher triggers a notification,
`ClaudeNotify.app` appears briefly in the Dock with a bouncing icon. Visually distracting.

> **macOS quirk #4:** By default, any `.app` launched via `open` is a regular GUI application — it gets a Dock icon, a
> menu bar entry, and the bounce animation. To make it a background-only agent, `LSUIElement` must be set to `true` in
`Info.plist`.

**Fix:** Add `LSUIElement=true` via PlistBuddy (and re-sign after, per quirk #2).

**v0.5–v0.7 — Everything works, but the icon is still the generic AppleScript scroll.** The `.icns` file is correctly
injected (277KB, verified), `lsregister -f` is called, the `CFBundleIconFile` points to the right file. Yet Finder and
Notification Center stubbornly show the old generic icon.

> **macOS quirk #5:** macOS caches app icons at multiple levels — Launch Services, `com.apple.iconservices` (per-user in
`/private/var/folders/`), and Notification Center's own cache. The cache is indexed partly by *filename*. Since
`osacompile` creates `applet.icns` and macOS cached it under that name during earlier launches, replacing the file's
*contents* doesn't invalidate the cache entry. Even `lsregister -f` and `touch app` are insufficient.

**Fix (nuclear option):**

1. Use a **unique icon filename** (`claude-notify.icns` instead of `applet.icns`) — macOS has no cache entry for this
   name
2. **Delete** `applet.icns` entirely — no fallback to the cached generic
3. Set `CFBundleIconFile=claude-notify` and remove `CFBundleIconName` (asset catalog key that conflicts)
4. Flush `com.apple.iconservices` cache: `find /private/var/folders -name "com.apple.iconservices" -exec rm -rf`
5. Flush Notification Center cache: `rm -rf $(getconf DARWIN_USER_DIR)com.apple.notificationcenter`
6. `killall NotificationCenter && killall Dock`
7. `lsregister -u` (unregister stale) then `lsregister -f` (force re-register)

**v1.0 — Public release.** All personal identifiers (`com.masada.*`) replaced with project-scoped identifiers (
`dev.claude-code-sounds.*`). Generated scripts (watcher, uninstall) contain no hardcoded personal paths.

**v1.0.1 — Zombie reap fix.** After ~20 days of uptime, the watcher
stopped spawning new children silently. Root cause: `afplay &` left
zombie children the shell never reaped, eventually exhausting the
process table. Fix: detach all children via
`( cmd >/dev/null 2>&1 & disown )` subshell pattern + `trap '' CHLD`
for kernel auto-reap.

**v1.0.2 — Idempotent install fix.** Re-running the installer from
`~/.claude-sounds/` itself caused `cp` to fail on identical files.
With `set -e`, this killed the script *after* step 0 had already
removed the existing ClaudeNotify.app — leaving the system with no
app at all and notifications falling back to generic icons. Fix:
use `cmp -s` to test file equality before copying.

### Summary

| Version   | Symptom                             | Root cause                                             | macOS quirk                                                               |
|-----------|-------------------------------------|--------------------------------------------------------|---------------------------------------------------------------------------|
| v0.1      | Silent notification drop            | `osascript app` → no PSN                               | Apps need a real process launch for notifications                         |
| v0.2      | Error -67030, no notification       | Post-modification signature invalid                    | osacompile signs; any edit breaks it                                      |
| v0.3      | App absent from Notification Center | App not in ~/Applications                              | Notification permissions require sanctioned paths                         |
| v0.4      | Dock bounce on every notification   | Missing LSUIElement                                    | Background agents must opt out of GUI                                     |
| v0.5–v0.7 | Stale generic icon                  | Multi-layer icon cache indexed by filename             | Icon caches survive file replacement; only name change + full flush works |
| v1.0      | Hardcoded personal identifiers      | Pre-release oversight                                  | N/A — code hygiene for open source                                        |
| v1.0.1    | Watcher unresponsive after 20d      | Zombie child accumulation                              | Background shells need explicit detach + SIGCHLD handling                 |
| v1.0.2    | Icon silently reverts to generic    | Installer crashed post-cleanup on `cp` identical files | `set -e` + `cp` return 1 on identical = hidden foot-gun                   |

### Lessons learned

**macOS treats notifications as a first-class security boundary.** Every layer — code signing, app location, process
registration, icon caching — is designed to prevent spoofing. There's no single "make it work" flag; you have to satisfy
all layers simultaneously.

**Icon caching is the most hostile.** It survives app deletion, re-signing, `lsregister`, and `touch`. The only reliable
approach is to avoid filename collisions with previously cached entries and nuke the cache directories.

**`osacompile` is a trap for customization.** It produces a working, signed app — but the moment you customize
anything (icon, bundle ID, plist keys), the signature breaks silently. Apple doesn't document this because the intended
workflow is Xcode, not shell scripts.

## Troubleshooting

| Issue                 | Fix                                                                                                                    |
|-----------------------|------------------------------------------------------------------------------------------------------------------------|
| No sound              | `tail -5 ~/.claude-sounds/watcher.log` — if empty, restart launchd                                                     |
| No notification       | `printf 'test\|test' > /tmp/.claude-notify-msg && open ~/Applications/ClaudeNotify.app` — check Notifications settings |
| Wrong icon            | Re-run `bash ~/.claude-sounds/install-sounds.sh`                                                                       |
| App bounces in Dock   | Re-run installer (sets LSUIElement)                                                                                    |
| Error -67030 in logs  | Re-run installer (re-signs bundle)                                                                                     |
| Sound plays 2x        | `pkill -f watcher.sh` then restart launchd                                                                             |
| Container can't write | Add bind mount to `devcontainer.json`                                                                                  |

## License

MIT
