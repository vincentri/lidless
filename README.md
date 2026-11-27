<p align="center">
  <img src="assets/logo.png" width="160" alt="Lidless logo: a closed laptop with steam rising">
</p>

<h1 align="center">Lidless</h1>

<p align="center">
  Keep your Mac awake with the lid closed.<br>
  Slack, Orca, downloads and builds keep running while your laptop is in your bag.
</p>

---

Normally, closing a MacBook's lid puts it to sleep, and tools like `caffeinate` can't prevent that. Lidless can. It's a small menu bar app with a root helper that keeps the Mac fully awake only while you want it to, and it restores sleep automatically when the battery is low, the Mac gets too hot, or the app stops.

- macOS 13 Ventura or later, Apple Silicon and Intel
- Free and open source (MIT). No App Store, no Apple account.

## Install

Paste into Terminal:

```bash
curl -fsSL https://github.com/vincentri/lidless/releases/latest/download/install.sh | bash
```

- It asks for your Mac password once, because the helper that changes sleep settings runs as root.
- The download is checked against the release's `SHA256SUMS` before anything is installed.
- A ☕ cup icon appears in the menu bar, and Lidless starts automatically at login.

> **Why curl and not a download link?** Browsers mark downloaded apps as quarantined, and macOS then blocks apps that aren't notarized by Apple. `curl` doesn't set that flag. Lidless is open source and ad-hoc signed, but not notarized.

## Quick start

1. Click the **☕ icon**, then **Settings…**.
2. Tick the apps that should keep your Mac awake, for example **Slack** and **Orca**.
3. Leave the mode on **Auto**.
4. Close the lid. While any ticked app is running, the Mac stays awake.

To check that it's working:

```bash
pmset -g | grep SleepDisabled   # 1 = awake with lid closed, 0 = normal sleep
```

## Modes

| Mode | What happens |
|------|--------------|
| **Off** | Normal Mac sleep. |
| **Auto** (default) | Stays awake while any app you ticked in Settings is running. Normal sleep returns 60 seconds after the last one quits. |
| **On** | Always stays awake until you switch it off. |

### Menu bar icon

| Icon | Meaning |
|------|---------|
| ☕ filled cup | Keeping the Mac awake: closing the lid is safe |
| ☕ empty cup | Auto mode, waiting: no ticked app is running |
| 💤 moon | Off |
| ⚠️ triangle | Wants to stay awake but can't: the safety guard tripped or the helper isn't running |

> Locking the screen (⌃⌘Q) never stops your apps. Only sleep does. Lidless prevents sleep.

## Safety

A Mac that's running in a closed bag gets warm and drains its battery. Lidless restores normal sleep, and sends a notification, when:

| Guard | Default | Can be turned off? |
|-------|---------|--------------------|
| Battery at or below threshold, while unplugged | 10% | Yes, set it to 0 in Settings |
| Mac too hot (`serious` or `critical` thermal state) | on | No |
| Lidless quits or crashes | on | No |

The crash guard doesn't rely on the app: the root helper notices the dropped connection and restores sleep within a second.

## Updates

Lidless checks GitHub once a day. To check now, open **Settings → Check for Updates**. **Install Update** re-runs the installer and asks for your password once.

You can also update from Terminal at any time by running the install command again.

## Uninstall

Choose **Uninstall…** in the menu bar, or run:

```bash
curl -fsSL https://github.com/vincentri/lidless/releases/latest/download/install.sh | bash -s -- --uninstall
```

Either way, normal sleep is restored first, then the app, the helper and the login item are removed.

## Troubleshooting

| Problem | Fix |
|---------|-----|
| Icon shows ⚠️ "Helper not running" | Run the install command again. Check `sudo launchctl print system/io.github.vincentri.lidless.helper` |
| Mac still sleeps with the lid closed | Make sure the icon is a filled cup (`SleepDisabled 1`). In Auto, at least one ticked app must be running |
| Mac stays awake when it shouldn't | Switch to **Off**, or quit Lidless. If it's still stuck, run `sudo pmset -a disablesleep 0` |
| No notifications | Allow them in System Settings → Notifications → Lidless |
| Logs | `/var/log/lidless-helper.log` |

## How it works

```
Lidless.app (you)  ──holds open──▶  /var/run/lidless.sock  ──▶  lidless-helper (root)
   menu bar UI                       owned by you, 0600         runs `pmset -a disablesleep 1/0`
   picks when to stay awake                                     checks battery + heat every 30s
```

- **`lidless-helper`** is a LaunchDaemon in `/Library/PrivilegedHelperTools`, owned by root. It's the only part that touches sleep settings. It keeps the Mac awake only while the app holds the socket open, so if the app quits or crashes, sleep comes back.
- **Socket access** is limited to your user: file permissions `0600`, and every connection is checked with `getpeereid`.
- **Trust:** installing puts a root helper on your Mac. Only install from this repo, and feel free to read [`install.sh`](install.sh) first.

## Develop

Requires Xcode (SwiftUI's `@State` needs its macro plugins; Command Line Tools alone fail to build).

```bash
swift test                                  # policy tests
./scripts/bundle.sh 0.1.0                   # -> dist/Lidless.app, Lidless.zip, SHA256SUMS
LIDLESS_ZIP=dist/Lidless.zip ./install.sh   # install your local build
```

| Path | What |
|------|------|
| `Sources/LidlessCore` | The awake-or-sleep decision (tested), socket protocol |
| `Sources/lidless-helper` | Root daemon |
| `Sources/Lidless` | Menu bar app |
| `install.sh` | Install, update, uninstall |
| `assets/` | Logo (`logo.svg`) and app icon (`AppIcon.icns`) |

To regenerate the PNG from the SVG: `swift scripts/render-icon.swift assets/logo.svg assets/logo.png 512`.

**Release:** push a tag such as `v0.1.0`. GitHub Actions runs the tests, builds the app, and attaches `Lidless.zip`, `install.sh` and `SHA256SUMS` to the release.

### Manual smoke test

1. Install. The cup icon appears, and `pmset -g` shows `SleepDisabled 0`.
2. Mode **On**: `SleepDisabled 1`. Close the lid for 2 minutes. Slack should still be connected when you open it.
3. Run `pkill -9 -x Lidless`: `SleepDisabled 0` within a second.
4. **Auto** with Slack ticked: quit Slack, wait 60s, and see `SleepDisabled 0`.
5. On battery, set the threshold above the current charge: sleep is restored and a notification appears.
6. Uninstall: everything is removed and `SleepDisabled 0`.

## License

[MIT](LICENSE)
