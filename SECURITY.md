# Security Policy

## Scope & Data Boundary

CodexBar Calendar is a local-only macOS menu bar utility with **no network code, no telemetry, and no stored API keys or cookies**.

- **Calendar permission:** Requests macOS **Full Calendar Access** (`com.apple.security.personal-information.calendars`) solely to create, update, and optionally remove events inside its dedicated calendar (default: `CodexBar Quotas`) tagged with `[codexbar-cal:v1:...]`. Personal calendars and untagged events are never modified.
- **App Sandbox:** Disabled only so the app can invoke `/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI usage --format json` on manual sync and write hook rules into `~/.config/codexbar/config.json` (with `.bak` backup and `0600` permissions) when explicitly requested.
- **Hook relay helper (`CodexBarCalendarHook`):** Local 60-line Swift binary ([`Sources/HookRelayMain.swift`](Sources/HookRelayMain.swift)) with zero network or EventKit calls. Writes bounded JSON payloads (`<= 1 MiB`) into `~/Library/Application Support/CodexBarCalendar/inbox/` (`0700` dir / `0600` files) and notifies the main app to import and delete them.

## Reporting a Vulnerability

Please report security issues privately via GitHub Security Advisories or directly to the repository maintainer rather than opening a public issue.
