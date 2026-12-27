# CodexBar Calendar

Tiny native macOS menu bar utility (`LSUIElement`, no Dock icon when Settings is closed, no calendar UI inside the app) that syncs **CodexBar** quota windows and reset times straight into a dedicated calendar layer in Apple **Calendar.app** (default: `CodexBar Quotas`).

It expects **CodexBar** to already be installed and configured — it stores zero API keys, cookies, or provider logic.

<p align="center">
  <img src="docs/screenshots/settings-general.png" alt="CodexBar Calendar General Settings" width="380">
  <img src="docs/screenshots/settings-calendar.png" alt="CodexBar Calendar Event Settings" width="380">
</p>

## Features

- **Native macOS menu & Settings:** `NSStatusItem` + `NSMenu` with a Klack-inspired frosted sidebar Settings window (`General`, `Calendar`, `Automation`, `About`).
- **Hideable menu bar icon:** toggle **Show in menu bar** off and reopen the app from Spotlight or Finder whenever you want Settings.
- **Generic multi-provider support:** reads `primary`, `secondary`, and `tertiary` slots across any provider CodexBar reports (Codex, Grok, Claude, etc.).
  - Short windows (`<= 360 min`, e.g. Codex 5h Session): active window block + 15-min reset marker.
  - Long windows (`> 360 min`, e.g. Codex / Grok Weekly): 15-min reset marker only.
- **Alerts before reset:** optional Calendar.app notifications (`At reset time`, `5m`, `10m`, `15m`, `30m`, or `1h` before).
- **No duplicates:** events carry `[codexbar-cal:v1:<provider>:<slot>:<kind>]` in notes so rolling windows update in place.
- **Clean past events:** optional **Remove Past Events Automatically** toggle sweeps ended managed events without touching personal calendars.
- **Push updates via CodexBar Hooks:** bundled `CodexBarCalendarHook` relay forwards `usage_updated`, `quota_reset`, and `quota_reached` events via a private `0700` inbox + distributed notification so Calendar permission stays owned by the app.
- **Sparkle 2 auto-updates:** integrated via `Sparkle.framework` (activates automatically once `SPARKLE_PUBLIC_KEY` and signed releases are configured).

## Install

### Homebrew

```bash
brew tap imanuragbanerjee/tap
brew install --cask codexbar-calendar
```

### Build from source

```bash
./test.sh
./build.sh
open .build/CodexBarCalendar.app
```

Build a release zip + SHA256:

```bash
./build.sh release
```

### Dry-run preview (no Calendar permission needed)

```bash
.build/CodexBarCalendar.app/Contents/MacOS/CodexBarCalendar --dry-run
```

## Setup

1. Click the menu bar icon and choose **Sync Now** (approve Full Calendar Access once).
2. Press **`⌘,`** (or choose **Settings…**) to configure target calendar name, event types, alert lead time, auto-remove, menu bar visibility, and Launch at Login.
3. *(Optional)* Open **Settings → Automation** and click **Install Hook Rules** (backs up `~/.config/codexbar/config.json` to `config.json.bak` first).
4. In **Calendar.app**, press **`⌥⌘S`** to see the separate `CodexBar Quotas` calendar in the sidebar.

> **Moving the app:** If you move `CodexBarCalendar.app` out of `.build/` into `/Applications/`, click **Update Hook Rules** once in **Settings → Automation** so CodexBar points at the new helper path.

## Permissions

- **Calendar (Full Access):** needed to find and update existing events in place rather than creating duplicates.
- **No App Sandbox:** needed only to invoke `/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI` on manual sync.
- **No Keychain / browser cookies / network logic** in this app.

See [`SECURITY.md`](SECURITY.md) for full details.

## Releasing

Tagging a SemVer release (`git tag v0.1.0 && git push --tags`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml) to test, build, sign, notarize, generate checksums + Sparkle `appcast.xml`, and create a GitHub Release.

Repository secrets:
- Signing: `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`
- Notarization: `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `APPLE_TEAM_ID`
- Sparkle: `SPARKLE_PUBLIC_KEY` (and `SPARKLE_PRIVATE_KEY` for signing `appcast.xml`)

## License

[MIT](LICENSE) © 2026 Anurag Banerjee
