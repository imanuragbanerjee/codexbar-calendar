import Foundation

enum EventPlanner {
    static let resetMarkerDuration: TimeInterval = 15 * 60

    static func planEvents(for windows: [QuotaWindow], settings: AppSettings, now: Date = Date()) -> [CalendarEventPlan] {
        var plans: [CalendarEventPlan] = []
        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .medium
        timeFormatter.timeStyle = .short

        for window in windows {
            let baseKey = "\(window.provider.lowercased()):\(window.slot)"
            let notes = buildNotes(for: window, formatter: timeFormatter)

            if window.isShortWindow {
                if settings.includeShortWindowBlocks, let minutes = window.windowMinutes, minutes > 0 {
                    let start = window.resetsAt.addingTimeInterval(-Double(minutes) * 60)
                    let title = "\(window.providerDisplayName) · \(shortLabel(for: window)) (\(window.remainingPercent)% left)"
                    plans.append(
                        CalendarEventPlan(
                            key: "\(baseKey):window",
                            provider: window.provider.lowercased(),
                            slot: window.slot,
                            kind: .windowBlock,
                            title: title,
                            startDate: start,
                            endDate: window.resetsAt,
                            notes: notes,
                            alertOffsetSeconds: nil
                        )
                    )
                }

                if settings.includeShortResetMarkers {
                    let title = "\(window.providerDisplayName) · \(window.label) Resets"
                    plans.append(resetMarkerPlan(for: window, baseKey: baseKey, title: title, notes: notes, settings: settings))
                }
            } else if settings.includeLongResetMarkers {
                let title = "\(window.providerDisplayName) · \(window.label) Resets (\(window.remainingPercent)% left)"
                plans.append(resetMarkerPlan(for: window, baseKey: baseKey, title: title, notes: notes, settings: settings))
            }
        }

        if settings.removeEndedEvents {
            plans.removeAll { $0.endDate <= now }
        }

        return plans
    }

    private static func buildNotes(for window: QuotaWindow, formatter: DateFormatter) -> String {
        var lines: [String] = [
            "Provider: \(window.providerDisplayName)",
            "Window: \(window.label)" + (window.windowMinutes.map { " (\($0)m)" } ?? ""),
            "Usage: \(window.roundedUsedPercent)% used (\(window.remainingPercent)% left)"
        ]
        if let pace = window.paceSummary {
            lines.append("Pace: \(pace)")
        }
        if let updatedAt = window.updatedAt {
            lines.append("Updated: \(formatter.string(from: updatedAt))")
        }
        return lines.joined(separator: "\n")
    }

    private static func resetMarkerPlan(
        for window: QuotaWindow,
        baseKey: String,
        title: String,
        notes: String,
        settings: AppSettings
    ) -> CalendarEventPlan {
        let offset: TimeInterval? = settings.addAlertAtReset
            ? -Double(max(0, settings.alertMinutesBefore)) * 60
            : nil
        return CalendarEventPlan(
            key: "\(baseKey):reset",
            provider: window.provider.lowercased(),
            slot: window.slot,
            kind: .resetMarker,
            title: title,
            startDate: window.resetsAt,
            endDate: window.resetsAt.addingTimeInterval(resetMarkerDuration),
            notes: notes,
            alertOffsetSeconds: offset
        )
    }

    private static func shortLabel(for window: QuotaWindow) -> String {
        guard let minutes = window.windowMinutes else { return window.label }
        let hours = minutes / 60
        if minutes % 60 == 0 && hours > 0 && !window.label.lowercased().contains("\(hours)h") {
            return "\(hours)h \(window.label)"
        }
        return window.label
    }
}
