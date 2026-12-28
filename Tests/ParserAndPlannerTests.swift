import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        exit(1)
    }
}

@main
struct ParserAndPlannerTests {
    static func main() throws {
        try testCLIUsagePayload()
        try testHookPayloadFractions()
        try testHookSingleWindowQuotaReached()
        try testSettingsFiltering()
        try testEmptyAndMissingResetSkipped()
        try testPartialProviderErrorArray()
        try testRemoveEndedEvents()
        try testSettingsBackwardCompatibility()
        print("All ParserAndPlannerTests passed.")
    }

    private static func testCLIUsagePayload() throws {
        let json = """
        [
          {
            "provider": "codex",
            "rateWindowLabels": {
              "primary": "Session",
              "secondary": "Weekly"
            },
            "pace": {
              "secondary": {
                "summary": "40% in deficit | Runs out in 12h 54m"
              }
            },
            "usage": {
              "primary": {
                "resetsAt": "2026-12-27T18:16:10Z",
                "usedPercent": 100,
                "windowMinutes": 300
              },
              "secondary": {
                "resetsAt": "2027-01-03T02:51:31Z",
                "usedPercent": 47,
                "windowMinutes": 10080
              },
              "tertiary": null,
              "updatedAt": "2026-12-27T14:17:37Z"
            }
          },
          {
            "provider": "grok",
            "rateWindowLabels": {
              "primary": "Weekly"
            },
            "usage": {
              "primary": {
                "resetsAt": "2027-01-02T05:40:33Z",
                "usedPercent": 17.768147345612135,
                "windowMinutes": 10080
              },
              "secondary": null,
              "tertiary": null,
              "updatedAt": "2026-12-27T14:17:41Z"
            }
          }
        ]
        """.data(using: .utf8)!

        let windows = try CodexBarPayloadParser.parse(data: json)
        expect(windows.count == 3, "Expected 3 windows, got \(windows.count)")

        let codexSession = windows[0]
        expect(codexSession.provider == "codex", "codex provider mismatch")
        expect(codexSession.isShortWindow, "codex 300m should be short")
        expect(codexSession.remainingPercent == 0, "codex session should be 0% left")

        let grokWeekly = windows[2]
        expect(grokWeekly.provider == "grok", "grok provider mismatch")
        expect(!grokWeekly.isShortWindow, "grok 10080m should be long")
        expect(grokWeekly.roundedUsedPercent == 18, "grok float should round to 18")
        expect(grokWeekly.remainingPercent == 82, "grok remaining should be 82")

        var settings = AppSettings()
        settings.addAlertAtReset = true
        settings.alertMinutesBefore = 10
        let plans = EventPlanner.planEvents(for: windows, settings: settings)
        // Codex primary (block + reset), Codex secondary (reset), Grok primary (reset)
        expect(plans.count == 4, "Expected 4 events, got \(plans.count)")
        expect(plans[0].key == "codex:primary:window", "unexpected key \(plans[0].key)")
        expect(plans[0].title == "Codex · 5h Session", "expected clean timeless title, got \(plans[0].title)")
        expect(!plans[0].notes.contains("Usage:"), "notes should not include stale usage percentages")
        expect(plans[0].endDate.timeIntervalSince(plans[0].startDate) == 300 * 60, "5h window length mismatch")
        expect(plans[0].alertOffsetSeconds == nil, "window block should not alert by default")
        expect(plans[1].key == "codex:primary:reset", "unexpected key \(plans[1].key)")
        expect(plans[1].alertOffsetSeconds == -600, "reset marker should alert 10m before when enabled")
        expect(plans[2].key == "codex:secondary:reset", "unexpected key \(plans[2].key)")
        expect(plans[2].title == "Codex · Weekly Resets", "unexpected codex weekly title: \(plans[2].title)")
        expect(plans[3].key == "grok:primary:reset", "unexpected key \(plans[3].key)")
        expect(plans[3].title == "Grok · Weekly Resets", "unexpected grok title: \(plans[3].title)")
    }

    private static func testHookPayloadFractions() throws {
        // CodexBar hooks emit usagePercent / secondaryUsagePercent as 0...1 fractions.
        let json = """
        {
          "event": "usage_updated",
          "provider": "codex",
          "usagePercent": 1.0,
          "windowMinutes": 300,
          "resetAt": "2026-12-28T11:55:58.000Z",
          "secondaryUsagePercent": 0.31,
          "secondaryWindowMinutes": 10080,
          "secondaryResetAt": "2027-01-04T01:12:20Z",
          "timestamp": "2026-12-28T09:48:39Z"
        }
        """.data(using: .utf8)!

        let windows = try CodexBarPayloadParser.parse(data: json)
        expect(windows.count == 2, "Expected 2 hook windows, got \(windows.count)")
        expect(windows[0].label == "5h Session", "expected inferred 5h Session label, got \(windows[0].label)")
        expect(windows[0].roundedUsedPercent == 100, "expected 1.0 fraction to equal 100% used, got \(windows[0].roundedUsedPercent)")
        expect(windows[0].remainingPercent == 0, "expected 0% left, got \(windows[0].remainingPercent)")
        expect(windows[1].label == "Weekly", "expected inferred Weekly label, got \(windows[1].label)")
        expect(windows[1].roundedUsedPercent == 31, "expected 0.31 fraction to equal 31% used, got \(windows[1].roundedUsedPercent)")
        expect(windows[1].remainingPercent == 69, "expected 69% left, got \(windows[1].remainingPercent)")
    }

    private static func testHookSingleWindowQuotaReached() throws {
        let sessionJSON = """
        {
          "event": "quota_reached",
          "provider": "claude",
          "resetAt": "2026-12-28T12:00:00Z",
          "timestamp": "2026-12-28T09:00:00Z",
          "usagePercent": 1.0,
          "window": "session"
        }
        """.data(using: .utf8)!

        let sessionWindows = try CodexBarPayloadParser.parse(data: sessionJSON)
        expect(sessionWindows.count == 1, "Expected 1 session window")
        expect(sessionWindows[0].slot == "primary", "Expected primary slot for session")
        expect(sessionWindows[0].isShortWindow, "Expected session window to be short")
        expect(sessionWindows[0].windowMinutes == 300, "Expected 300m inferred for session")
        expect(sessionWindows[0].roundedUsedPercent == 100, "Expected 100% used")

        let weeklyJSON = """
        {
          "event": "quota_reset",
          "provider": "codex",
          "resetAt": "2027-01-04T01:12:20Z",
          "timestamp": "2026-12-28T09:00:00Z",
          "usagePercent": 0.0,
          "window": "weekly"
        }
        """.data(using: .utf8)!

        let weeklyWindows = try CodexBarPayloadParser.parse(data: weeklyJSON)
        expect(weeklyWindows.count == 1, "Expected 1 weekly window")
        expect(weeklyWindows[0].slot == "secondary", "Expected secondary slot for weekly-only hook")
        expect(!weeklyWindows[0].isShortWindow, "Expected weekly window to be long")
        expect(weeklyWindows[0].windowMinutes == 10080, "Expected 10080m inferred for weekly")
    }

    private static func testSettingsFiltering() throws {
        let json = """
        [
          {
            "provider": "codex",
            "usage": {
              "primary": {
                "resetsAt": "2026-12-27T18:16:10Z",
                "usedPercent": 50,
                "windowMinutes": 300
              },
              "secondary": {
                "resetsAt": "2027-01-03T02:51:31Z",
                "usedPercent": 20,
                "windowMinutes": 10080
              }
            }
          }
        ]
        """.data(using: .utf8)!

        let windows = try CodexBarPayloadParser.parse(data: json)
        var settings = AppSettings()
        settings.includeShortWindowBlocks = false
        settings.includeShortResetMarkers = true
        settings.includeLongResetMarkers = false

        let plans = EventPlanner.planEvents(for: windows, settings: settings)
        expect(plans.count == 1, "Expected 1 filtered plan, got \(plans.count)")
        expect(plans[0].key == "codex:primary:reset", "Expected only short reset marker")
    }

    private static func testEmptyAndMissingResetSkipped() throws {
        let json = """
        [
          {
            "provider": "foo",
            "usage": {
              "primary": {
                "usedPercent": 10,
                "windowMinutes": 300
              }
            }
          }
        ]
        """.data(using: .utf8)!

        let windows = try CodexBarPayloadParser.parse(data: json)
        expect(windows.isEmpty, "Missing resetsAt should be skipped")
    }

    private static func testPartialProviderErrorArray() throws {
        let json = """
        [
          {
            "provider": "codex",
            "error": {
              "code": 1,
              "message": "Network error"
            }
          },
          {
            "provider": "grok",
            "rateWindowLabels": { "primary": "Weekly" },
            "usage": {
              "primary": {
                "resetsAt": "2027-01-02T05:40:33Z",
                "usedPercent": 20,
                "windowMinutes": 10080
              }
            }
          }
        ]
        """.data(using: .utf8)!

        let parsed = try CodexBarPayloadParser.parseWithWarnings(data: json)
        expect(parsed.windows.count == 1, "Expected 1 healthy provider window, got \(parsed.windows.count)")
        expect(parsed.windows[0].provider == "grok", "Expected grok window to be preserved")
        expect(parsed.warnings.count == 1, "Expected 1 warning for errored provider")
        expect(parsed.warnings[0].contains("codex"), "Expected codex warning message")
    }

    private static func testRemoveEndedEvents() throws {
        let json = """
        [
          {
            "provider": "codex",
            "usage": {
              "primary": {
                "resetsAt": "2026-12-27T18:16:10Z",
                "usedPercent": 100,
                "windowMinutes": 300
              },
              "secondary": {
                "resetsAt": "2027-01-03T02:51:31Z",
                "usedPercent": 47,
                "windowMinutes": 10080
              }
            }
          }
        ]
        """.data(using: .utf8)!

        let windows = try CodexBarPayloadParser.parse(data: json)
        var settings = AppSettings()
        settings.removeEndedEvents = true

        // After the 5h reset marker has ended (18:16:10Z + 15m = 18:31:10Z), only the future weekly reset remains.
        let afterSessionReset = CodexBarDateParser.parse("2026-12-27T19:00:00Z")!
        let plans = EventPlanner.planEvents(for: windows, settings: settings, now: afterSessionReset)
        expect(plans.count == 1, "Expected only future weekly reset, got \(plans.count)")
        expect(plans[0].key == "codex:secondary:reset", "Expected codex:secondary:reset")
    }

    private static func testSettingsBackwardCompatibility() throws {
        // Older saved settings JSON missing newer fields should decode with defaults.
        let legacyJSON = """
        {
          "calendarName": "My AI Quotas",
          "includeShortWindowBlocks": false
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        expect(decoded.calendarName == "My AI Quotas", "Expected preserved calendarName")
        expect(!decoded.includeShortWindowBlocks, "Expected preserved includeShortWindowBlocks")
        expect(decoded.showInMenuBar, "Expected default showInMenuBar = true")
        expect(decoded.menuClickAction == .openSettings, "Expected default menuClickAction = .openSettings")
        expect(decoded.preferredSourceID == "", "Expected default preferredSourceID = empty")
    }
}
