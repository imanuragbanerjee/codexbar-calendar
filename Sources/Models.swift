import Foundation

enum MenuBarClickAction: String, Codable, Equatable, CaseIterable, Sendable {
    case showMenu
    case openSettings
    case syncNow

    var title: String {
        switch self {
        case .showMenu: "Show menu"
        case .openSettings: "Open Settings"
        case .syncNow: "Sync now"
        }
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var calendarName: String = "CodexBar Quotas"
    var includeShortWindowBlocks: Bool = true
    var includeShortResetMarkers: Bool = true
    var includeLongResetMarkers: Bool = true
    var addAlertAtReset: Bool = false
    var alertMinutesBefore: Int = 0
    var removeEndedEvents: Bool = false
    var showInMenuBar: Bool = true
    var menuClickAction: MenuBarClickAction = .openSettings
    var preferredSourceID: String = ""

    static let defaultsKey = "codexbar.calendar.settings.v1"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        calendarName = try c.decodeIfPresent(String.self, forKey: .calendarName) ?? "CodexBar Quotas"
        includeShortWindowBlocks = try c.decodeIfPresent(Bool.self, forKey: .includeShortWindowBlocks) ?? true
        includeShortResetMarkers = try c.decodeIfPresent(Bool.self, forKey: .includeShortResetMarkers) ?? true
        includeLongResetMarkers = try c.decodeIfPresent(Bool.self, forKey: .includeLongResetMarkers) ?? true
        addAlertAtReset = try c.decodeIfPresent(Bool.self, forKey: .addAlertAtReset) ?? false
        alertMinutesBefore = try c.decodeIfPresent(Int.self, forKey: .alertMinutesBefore) ?? 0
        removeEndedEvents = try c.decodeIfPresent(Bool.self, forKey: .removeEndedEvents) ?? false
        showInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? true
        menuClickAction = try c.decodeIfPresent(MenuBarClickAction.self, forKey: .menuClickAction) ?? .openSettings
        preferredSourceID = try c.decodeIfPresent(String.self, forKey: .preferredSourceID) ?? ""
    }

    static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

struct QuotaWindow: Equatable, Sendable {
    let provider: String
    let slot: String
    let label: String
    let windowMinutes: Int?
    let resetsAt: Date
    let usedPercent: Double // Always normalized to 0...100
    let paceSummary: String?
    let updatedAt: Date?

    var isShortWindow: Bool {
        if let minutes = windowMinutes {
            return minutes <= 360
        }
        return false
    }

    var roundedUsedPercent: Int {
        Int(usedPercent.rounded())
    }

    var remainingPercent: Int {
        max(0, min(100, 100 - roundedUsedPercent))
    }

    var providerDisplayName: String {
        switch provider.lowercased() {
        case "codex": "Codex"
        case "openai": "OpenAI"
        case "claude": "Claude"
        case "grok": "Grok"
        case "xai": "xAI"
        case "gemini": "Gemini"
        case "cursor": "Cursor"
        case "copilot": "Copilot"
        case "opencode": "OpenCode"
        case "opencodego": "OpenCode Go"
        case "openrouter": "OpenRouter"
        case "deepseek": "DeepSeek"
        case "perplexity": "Perplexity"
        default: provider.capitalized
        }
    }
}

struct ParseResult: Equatable, Sendable {
    let windows: [QuotaWindow]
    let warnings: [String]
}

enum PlannedEventKind: String, Equatable, Sendable {
    case windowBlock = "window"
    case resetMarker = "reset"
}

struct CalendarEventPlan: Equatable, Sendable {
    let key: String
    let provider: String
    let slot: String
    let kind: PlannedEventKind
    let title: String
    let startDate: Date
    let endDate: Date
    let notes: String
    let alertOffsetSeconds: TimeInterval?

    var markerToken: String {
        "[codexbar-cal:v1:\(key)]"
    }

    var fullNotes: String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return markerToken
        }
        return "\(trimmed)\n\n\(markerToken)"
    }
}

enum CodexBarDateParser {
    private static let withFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ string: String?) -> Date? {
        guard let string = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !string.isEmpty else {
            return nil
        }
        return withFractional.date(from: string) ?? standard.date(from: string)
    }
}

enum CodexBarPayloadParser {
    static func parse(data: Data) throws -> [QuotaWindow] {
        try parseWithWarnings(data: data).windows
    }

    static func parseWithWarnings(data: Data) throws -> ParseResult {
        let obj = try JSONSerialization.jsonObject(with: data)
        if let array = obj as? [[String: Any]] {
            return parseCLIUsageArrayWithWarnings(array)
        }
        if let dict = obj as? [String: Any] {
            if dict["usage"] is [String: Any] {
                return parseCLIUsageArrayWithWarnings([dict])
            }
            return ParseResult(windows: parseHookPayload(dict), warnings: [])
        }
        return ParseResult(windows: [], warnings: [])
    }

    static func parseCLIUsageArrayWithWarnings(_ entries: [[String: Any]]) -> ParseResult {
        var result: [QuotaWindow] = []
        var warnings: [String] = []
        let slots = ["primary", "secondary", "tertiary"]

        for entry in entries {
            guard let provider = entry["provider"] as? String else {
                continue
            }
            if let errorDict = entry["error"] as? [String: Any],
               let message = nonEmptyString(errorDict["message"] as? String) {
                warnings.append("\(provider): \(message)")
                continue
            }
            guard let usage = entry["usage"] as? [String: Any] else {
                continue
            }
            let labels = entry["rateWindowLabels"] as? [String: Any]
            let pace = entry["pace"] as? [String: Any]
            let updatedAt = CodexBarDateParser.parse(usage["updatedAt"] as? String)

            for slot in slots {
                guard let window = usage[slot] as? [String: Any],
                      let resetsAt = CodexBarDateParser.parse(window["resetsAt"] as? String) else {
                    continue
                }
                let windowMinutes = intValue(window["windowMinutes"])
                let usedPercent = clampPercent(doubleValue(window["usedPercent"]) ?? 0)
                let label = nonEmptyString(labels?[slot] as? String) ?? inferLabel(windowMinutes: windowMinutes, slot: slot)
                let paceEntry = pace?[slot] as? [String: Any]
                let paceSummary = nonEmptyString(paceEntry?["summary"] as? String)

                result.append(
                    QuotaWindow(
                        provider: provider,
                        slot: slot,
                        label: label,
                        windowMinutes: windowMinutes,
                        resetsAt: resetsAt,
                        usedPercent: usedPercent,
                        paceSummary: paceSummary,
                        updatedAt: updatedAt
                    )
                )
            }
        }

        return ParseResult(windows: result, warnings: warnings)
    }

    static func parseHookPayload(_ dict: [String: Any]) -> [QuotaWindow] {
        guard let provider = nonEmptyString(dict["provider"] as? String) else {
            return []
        }
        let updatedAt = CodexBarDateParser.parse(
            (dict["timestamp"] as? String) ?? (dict["observedAt"] as? String)
        )
        let windowKind = nonEmptyString(dict["window"] as? String)?.lowercased()
        var result: [QuotaWindow] = []

        // CodexBar hook payloads emit `usagePercent` / `secondaryUsagePercent` as 0...1 fractions,
        // while `usedPercent` (CLI format fallback) is already 0...100.
        let primaryReset = CodexBarDateParser.parse(
            (dict["resetAt"] as? String) ?? (dict["resetsAt"] as? String)
        )
        let secondaryReset = CodexBarDateParser.parse(
            (dict["secondaryResetAt"] as? String) ?? (dict["secondaryResetsAt"] as? String)
        )

        if let primaryReset {
            let inferredMinutes = intValue(dict["windowMinutes"]) ?? minutesForWindowKind(windowKind)
            let slot: String = (secondaryReset == nil && windowKind == "weekly") ? "secondary" : "primary"
            let label = labelForWindowKind(windowKind) ?? inferLabel(windowMinutes: inferredMinutes, slot: slot)
            let usedPercent: Double
            if let fraction = doubleValue(dict["usagePercent"]) {
                usedPercent = clampPercent(fraction * 100.0)
            } else {
                usedPercent = clampPercent(doubleValue(dict["usedPercent"]) ?? 0)
            }

            result.append(
                QuotaWindow(
                    provider: provider,
                    slot: slot,
                    label: label,
                    windowMinutes: inferredMinutes,
                    resetsAt: primaryReset,
                    usedPercent: usedPercent,
                    paceSummary: nil,
                    updatedAt: updatedAt
                )
            )
        }

        if let secondaryReset {
            let minutes = intValue(dict["secondaryWindowMinutes"])
            let usedPercent: Double
            if let fraction = doubleValue(dict["secondaryUsagePercent"]) {
                usedPercent = clampPercent(fraction * 100.0)
            } else {
                usedPercent = clampPercent(doubleValue(dict["secondaryUsedPercent"]) ?? 0)
            }
            result.append(
                QuotaWindow(
                    provider: provider,
                    slot: "secondary",
                    label: inferLabel(windowMinutes: minutes, slot: "secondary"),
                    windowMinutes: minutes,
                    resetsAt: secondaryReset,
                    usedPercent: usedPercent,
                    paceSummary: nil,
                    updatedAt: updatedAt
                )
            )
        }

        return result
    }

    static func inferLabel(windowMinutes: Int?, slot: String) -> String {
        guard let minutes = windowMinutes else {
            return slot.capitalized
        }
        if minutes == 300 {
            return "5h Session"
        }
        if minutes < 1440 && minutes % 60 == 0 {
            return "\(minutes / 60)h Session"
        }
        if minutes < 1440 {
            return "\(minutes)m Window"
        }
        if minutes == 10080 {
            return "Weekly"
        }
        if minutes == 1440 {
            return "Daily"
        }
        if minutes >= 40000 {
            return "Monthly"
        }
        if minutes % 1440 == 0 {
            return "\(minutes / 1440)d Window"
        }
        return "\(minutes)m Window"
    }

    private static func minutesForWindowKind(_ kind: String?) -> Int? {
        switch kind {
        case "session": 300
        case "weekly": 10080
        case "daily": 1440
        default: nil
        }
    }

    private static func labelForWindowKind(_ kind: String?) -> String? {
        switch kind {
        case "session": "5h Session"
        case "weekly": "Weekly"
        case "daily": "Daily"
        default: nil
        }
    }

    private static func clampPercent(_ value: Double) -> Double {
        max(0, min(100, value))
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d.rounded()) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func nonEmptyString(_ s: String?) -> String? {
        guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
