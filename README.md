# CodexBar Calendar

Sync [CodexBar](https://github.com/steipete/CodexBar) quota windows and reset times into a dedicated calendar in Apple **Calendar.app**. No API keys, no cookies, no calendar UI inside the app.

macOS 14+ · Apple Silicon.

<p align="center">
  <img src="docs/screenshots/settings-general.png" alt="General settings" width="380">
  <img src="docs/screenshots/settings-calendar.png" alt="Calendar settings" width="380">
</p>

## Highlights

- **Dedicated calendar** (`CodexBar Quotas` by default) — your primary calendar is never modified.
- **Provider-agnostic** — handles short windows (5h block + reset marker) and long windows (reset marker only) across any CodexBar provider.
- **Zero duplicates** — rolling windows update in place; optional **Remove Past Events Automatically** sweeps ended ones.
- **Native alerts** — notify at reset time or 5–60 min before via Calendar.app.
- **Push updates** — optional CodexBar Hooks relay (`usage_updated`, `quota_reset`, `quota_reached`) with no polling.
- **Quiet & native** — hideable menu bar icon (reopen from Spotlight/Finder for Settings) and Sparkle 2 auto-updates in signed releases.

## Install

```bash
brew tap imanuragbanerjee/tap
brew install --cask codexbar-calendar
```

Or build from source:

```bash
./test.sh
./build.sh
open .build/CodexBarCalendar.app
```

Preview planned events without touching Calendar.app:

```bash
.build/CodexBarCalendar.app/Contents/MacOS/CodexBarCalendar --dry-run
```

## Setup

1. Launch the app, click **Sync Now**, and grant Full Calendar Access once.
2. Open **Settings…** (`⌘,`) to customize events, alerts, target calendar, or **Automation → Install Hook Rules**.
3. If you move the `.app` to `/Applications`, click **Update Hook Rules** once so CodexBar points at the new path.

## Privacy & Security

Requires **Full Calendar Access** solely to manage its own tagged events inside its dedicated calendar. App Sandbox is off only to invoke `CodexBarCLI` on manual sync. See [`SECURITY.md`](SECURITY.md) for details.

## License

[MIT](LICENSE) © 2026 Anurag Banerjee
