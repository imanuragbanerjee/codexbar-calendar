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
        try testHookPayload()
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
            "pace": {
              "primary": {
                "summary": "On pace | Lasts until reset"
              }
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
        expect(plans[0].endDate.timeIntervalSince(plans[0].startDate) == 300 * 60, "5h window length mismatch")
        expect(plans[0].alertOffsetSeconds == nil, "window block should not alert by default")
        expect(plans[1].key == "codex:primary:reset", "unexpected key \(plans[1].key)")
        expect(plans[1].alertOffsetSeconds == -600, "reset marker should alert 10m before when enabled")
        expect(plans[2].key == "codex:secondary:reset", "unexpected key \(plans[2].key)")
        expect(plans[2].notes.contains("40% in deficit"), "pace summary missing in notes")
        expect(plans[3].key == "grok:primary:reset", "unexpected key \(plans[3].key)")
        expect(plans[3].title == "Grok · Weekly Resets (82% left)", "unexpected grok title: \(plans[3].title)")
    }

    private static func testHookPayload() throws {
        let json = """
        {
          "event": "usage_updated",
          "provider": "codex",
          "usagePercent": 62.4,
          "windowMinutes": 300,
          "resetAt": "2026-12-27T18:16:10.000Z",
          "secondaryUsagePercent": 47,
          "secondaryWindowMinutes": 10080,
          "secondaryResetAt": "2027-01-03T02:51:31Z",
          "timestamp": "2026-12-27T14:20:00Z"
        }
        """.data(using: .utf8)!

        let windows = try CodexBarPayloadParser.parse(data: json)
        expect(windows.count == 2, "Expected 2 hook windows, got \(windows.count)")
        expect(windows[0].label == "5h Session", "expected inferred 5h Session label, got \(windows[0].label)")
        expect(windows[0].remainingPercent == 38, "expected 38% left, got \(windows[0].remainingPercent)")
        expect(windows[1].label == "Weekly", "expected inferred Weekly label, got \(windows[1].label)")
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

        let windows = try CodexBarPayloadParser.parse(data: json)
        expect(windows.count == 1, "Expected 1 healthy provider window, got \(windows.count)")
        expect(windows[0].provider == "grok", "Expected grok window to be preserved")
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
