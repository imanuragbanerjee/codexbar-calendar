# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Native macOS menu bar app (`NSStatusItem` + `NSMenu`) with toolbar-tabbed Settings window (`General`, `Calendar`, `Hooks`).
- Generic multi-provider parsing for `CodexBarCLI usage --format json` and CodexBar Hook `stdin` payloads across `primary`, `secondary`, and `tertiary` slots.
- EventKit sync into a dedicated calendar (`CodexBar Quotas`) with deterministic in-place upsert markers.
- Bundled `CodexBarCalendarHook` relay helper so Calendar permission stays owned by `CodexBarCalendar.app`.
- Optional **Remove Past Events Automatically** toggle.
- Custom slate-teal quota ring app icon (`AppIcon.icns`) and template menu bar icon.
- Configurable reset alert lead time (`At reset time`, `5m`, `10m`, `15m`, `30m`, `1h` before).
- Hideable menu bar icon toggle with reopen-to-foreground support.
- Sparkle 2.11.1 auto-updater integration (activates automatically when `SPARKLE_PUBLIC_KEY` is supplied).
- Rendered 2x Retina Settings screenshots (`docs/screenshots/`).
- Homebrew Cask (`packaging/homebrew/codexbar-calendar.rb`) and GitHub Actions CI/Release workflows.
