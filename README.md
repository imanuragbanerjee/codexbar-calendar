# CodexBar Calendar

Tiny native macOS menu bar utility (`LSUIElement`, no Dock icon, no calendar UI inside the app) that syncs **CodexBar** quota windows and reset times straight into a dedicated calendar layer in Apple **Calendar.app** (default: `CodexBar Quotas`).

It expects **CodexBar** to already be installed and configured — it stores zero API keys, cookies, or provider logic.

## Features

- **Native macOS menu & Settings:** `NSStatusItem` + `NSMenu` with a clean toolbar-tabbed Settings window (`General`, `Calendar`, `Hooks`).
- **Generic multi-provider support:** reads `primary`, `secondary`, and `tertiary` slots across any provider CodexBar reports (Codex, Grok, Claude, etc.).
  - Short windows (`<= 360 min`, e.g. Codex 5h Session): active window block + 15-min reset marker.
  - Long windows (`> 360 min`, e.g. Codex / Grok Weekly): 15-min reset marker only.
- **No duplicates:** events carry `[codexbar-cal:v1:<provider>:<slot>:<kind>]` in notes so rolling windows update in place.
- **Clean past events:** optional **Remove Past Events Automatically** toggle sweeps ended managed events without touching personal calendars.
- **Push updates via CodexBar Hooks:** bundled `CodexBarCalendarHook` relay forwards `usage_updated`, `quota_reset`, and `quota_reached` events via a local inbox + distributed notification so Calendar permission stays owned by the app.

## Build & Test

```bash
./test.sh
./build.sh
```

Build a release zip + SHA256 (for GitHub Releases / Homebrew Cask):

```bash
./build.sh release
```

### Dry-run preview (no Calendar permission needed)

```bash
.build/CodexBarCalendar.app/Contents/MacOS/CodexBarCalendar --dry-run
```

### Run

```bash
open .build/CodexBarCalendar.app
```

1. Click the menu bar quota-arc icon and choose **Sync Now** (approve Full Calendar Access once).
2. Press **`⌘,`** (or choose **Settings…**) to adjust target calendar name, event types, alerts, auto-remove, and Open at Login.
3. *(Optional)* Open **Settings → Hooks** and click **Install Hook Rules** (backs up `~/.config/codexbar/config.json` to `config.json.bak` first).
4. In **Calendar.app**, press **`⌥⌘S`** to see the separate `CodexBar Quotas` calendar in the sidebar.

## Homebrew (future tap draft)

A draft cask lives at [`packaging/homebrew/codexbar-calendar.rb`](packaging/homebrew/codexbar-calendar.rb). Once you create a `homebrew-tap` repository and publish a tagged release archive:

```bash
brew tap imanuragbanerjee/tap
brew install --cask codexbar-calendar
```

## Permissions

- **Calendar (Full Access):** needed to find and update existing events in place rather than creating duplicates.
- **No App Sandbox:** needed only to invoke `/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI` on manual sync.
- **No Keychain / browser cookies / network logic** in this app.

> **Moving the app:** If you move `CodexBarCalendar.app` out of `.build/` into `/Applications/`, click **Update Hook Rules** once in **Settings → Hooks** so CodexBar points at the new helper path.

## Releasing (when ready)

Tagging a SemVer release (`git tag v0.1.0 && git push --tags`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml) to build, test, archive, checksum, and create a **draft** GitHub Release. Developer ID signing and notarization activate automatically once you add these repository secrets:

- Signing: `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`
- Notarization: `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `APPLE_TEAM_ID`

## License

[MIT](LICENSE) © 2026 Anurag Banerjee
