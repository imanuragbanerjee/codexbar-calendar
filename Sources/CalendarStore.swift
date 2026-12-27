import AppKit
import EventKit
import Foundation

struct CalendarSourceOption: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let kind: String
    let isDefault: Bool
    let isLocal: Bool

    var displayLabel: String {
        isDefault ? "\(title) (Default)" : title
    }
}

struct SyncSummary: Equatable, Sendable {
    let created: Int
    let updated: Int
    let removed: Int
    let calendarName: String
}

enum CalendarStoreError: LocalizedError {
    case permissionDenied
    case noWritableSource

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Calendar access denied. Enable Full Access for CodexBar Calendar in System Settings → Privacy & Security → Calendars."
        case .noWritableSource:
            return "No writable calendar source was found on this Mac."
        }
    }
}

@MainActor
final class CalendarStore {
    private let store = EKEventStore()
    private var grantedThisSession = false
    private var needsReset = false

    static let markerPrefix = "[codexbar-cal:v1:"
    private static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!

    var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    var isDeniedOrRestricted: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    var hasFullAccess: Bool {
        // EventKit can briefly report stale status after a fresh prompt grant until next launch.
        if grantedThisSession || authorizationStatus == .fullAccess {
            return true
        }
        return false
    }

    @discardableResult
    func requestAccess() async throws -> Bool {
        if authorizationStatus == .fullAccess {
            grantedThisSession = true
            refreshStore(forceReset: needsReset)
            return true
        }

        // Bring LSUIElement menu bar app forward so the macOS TCC sheet isn't buried behind another window.
        NSApp.activate(ignoringOtherApps: true)
        let granted = try await store.requestFullAccessToEvents()
        if granted {
            grantedThisSession = true
            needsReset = true
            refreshStore(forceReset: true)
            return true
        }
        refreshStore(forceReset: true)
        throw CalendarStoreError.permissionDenied
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(Self.privacySettingsURL)
    }

    func availableWritableSources() -> [CalendarSourceOption] {
        guard hasFullAccess else { return [] }
        refreshStore(forceReset: needsReset)
        let allowed: Set<EKSourceType> = [.local, .calDAV, .exchange]
        let defaultSourceID = store.defaultCalendarForNewEvents?.source?.sourceIdentifier

        return store.sources
            .compactMap { source -> CalendarSourceOption? in
                guard allowed.contains(source.sourceType) else { return nil }
                // Exclude delegated/shared/subscribed CalDAV feeds (e.g. Holidays, sports feeds, Luma).
                if source.isDelegate { return nil }

                let writableCalendars = source.calendars(for: .event).filter {
                    $0.allowsContentModifications && $0.type != .subscription && $0.type != .birthday
                }

                // Always keep `.local` ("On My Mac"); require at least one writable non-subscribed calendar for cloud sources.
                if source.sourceType != .local && writableCalendars.isEmpty {
                    return nil
                }

                let kind: String = switch source.sourceType {
                case .local: "On My Mac"
                case .calDAV: "Cloud"
                case .exchange: "Exchange"
                default: "Other"
                }
                let rawTitle = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = rawTitle.isEmpty ? (source.sourceType == .local ? "On My Mac" : kind) : rawTitle

                return CalendarSourceOption(
                    id: source.sourceIdentifier,
                    title: title,
                    kind: kind,
                    isDefault: source.sourceIdentifier == defaultSourceID,
                    isLocal: source.sourceType == .local
                )
            }
            .sorted { lhs, rhs in
                if lhs.isLocal != rhs.isLocal { return lhs.isLocal }
                if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    func existingCalendarLocation(named name: String) -> String? {
        guard hasFullAccess else { return nil }
        refreshStore(forceReset: needsReset)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetName = trimmed.isEmpty ? "CodexBar Quotas" : trimmed
        guard let cal = store.calendars(for: .event).first(where: { $0.title == targetName && $0.allowsContentModifications }) else {
            return nil
        }
        let sourceTitle = cal.source?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return sourceTitle.isEmpty ? "On My Mac" : sourceTitle
    }

    func sync(
        plans: [CalendarEventPlan],
        calendarName: String,
        preferredSourceID: String = "",
        isFullSnapshot: Bool,
        enabledKinds: Set<PlannedEventKind>,
        removeEndedEvents: Bool = false
    ) throws -> SyncSummary {
        refreshStore(forceReset: needsReset)
        guard hasFullAccess else {
            throw CalendarStoreError.permissionDenied
        }

        let calendar = try findOrCreateCalendar(named: calendarName, preferredSourceID: preferredSourceID)

        // Query a wide range around now covering past/future rolling & monthly windows.
        let now = Date()
        let pastLookbackDays = removeEndedEvents ? -30 : -7
        let start = Calendar.current.date(byAdding: .day, value: pastLookbackDays, to: now)!
        let end = Calendar.current.date(byAdding: .day, value: 45, to: now)!
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
        let existingEvents = store.events(matching: predicate)

        var existingByKey: [String: EKEvent] = [:]
        var duplicatesToRemove: [EKEvent] = []

        for event in existingEvents {
            guard let key = Self.extractKey(from: event.notes) else { continue }
            if existingByKey[key] == nil {
                existingByKey[key] = event
            } else {
                duplicatesToRemove.append(event)
            }
        }

        var created = 0
        var updated = 0
        var removed = 0
        let plannedKeys = Set(plans.map(\.key))
        let scopedProviders = Set(plans.map(\.provider))

        for dup in duplicatesToRemove {
            try store.remove(dup, span: .thisEvent, commit: false)
            removed += 1
        }

        for plan in plans {
            if let existing = existingByKey[plan.key] {
                if apply(plan: plan, to: existing, calendar: calendar) {
                    try store.save(existing, span: .thisEvent, commit: false)
                    updated += 1
                }
            } else {
                let event = EKEvent(eventStore: store)
                _ = apply(plan: plan, to: event, calendar: calendar)
                try store.save(event, span: .thisEvent, commit: false)
                created += 1
            }
        }

        // Remove stale managed events:
        // - Always clean up ended managed events when `removeEndedEvents` is enabled
        // - Always clean up events whose kind was disabled (for scoped providers, or all on full snapshot)
        // - On non-empty full CLI snapshots, also remove events no longer reported by any provider
        //   (guarding against wiping the calendar during transient provider errors)
        let allowPruneMissing = isFullSnapshot && !plans.isEmpty
        for (key, event) in existingByKey where !plannedKeys.contains(key) {
            let parts = key.split(separator: ":").map(String.init)
            guard parts.count >= 3 else { continue }
            let provider = parts[0]
            let kind = PlannedEventKind(rawValue: parts[2])
            let shouldRemove: Bool
            if removeEndedEvents && event.endDate <= now {
                shouldRemove = true
            } else if allowPruneMissing {
                shouldRemove = true
            } else if let kind, !enabledKinds.contains(kind), (isFullSnapshot || scopedProviders.contains(provider)) {
                shouldRemove = true
            } else {
                shouldRemove = false
            }

            if shouldRemove {
                try store.remove(event, span: .thisEvent, commit: false)
                removed += 1
            }
        }

        try store.commit()
        return SyncSummary(created: created, updated: updated, removed: removed, calendarName: calendar.title)
    }

    func clearManagedEvents(calendarName: String) throws -> Int {
        refreshStore(forceReset: needsReset)
        guard hasFullAccess else {
            throw CalendarStoreError.permissionDenied
        }
        guard let calendar = store.calendars(for: .event).first(where: { $0.title == calendarName }) else {
            return 0
        }
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -30, to: now)!
        let end = Calendar.current.date(byAdding: .day, value: 90, to: now)!
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [calendar])
        var removed = 0
        for event in store.events(matching: predicate) where Self.extractKey(from: event.notes) != nil {
            try store.remove(event, span: .thisEvent, commit: false)
            removed += 1
        }
        try store.commit()
        return removed
    }

    private func refreshStore(forceReset: Bool) {
        if forceReset {
            store.reset()
            needsReset = false
        }
        store.refreshSourcesIfNecessary()
    }

    private func findOrCreateCalendar(named name: String, preferredSourceID: String) throws -> EKCalendar {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetName = trimmed.isEmpty ? "CodexBar Quotas" : trimmed
        if let existing = store.calendars(for: .event).first(where: { $0.title == targetName && $0.allowsContentModifications }) {
            return existing
        }

        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = targetName
        calendar.cgColor = NSColor.systemTeal.cgColor

        // Honor explicit user choice first; otherwise follow Calendar.app's default account
        // so alerts sync to other devices, then fall back to local or first writable cloud source.
        if !preferredSourceID.isEmpty,
           let preferred = store.sources.first(where: { $0.sourceIdentifier == preferredSourceID }) {
            calendar.source = preferred
        } else if let defaultSource = store.defaultCalendarForNewEvents?.source {
            calendar.source = defaultSource
        } else if let local = store.sources.first(where: { $0.sourceType == .local }) {
            calendar.source = local
        } else if let writable = store.sources.first(where: { $0.sourceType == .calDAV || $0.sourceType == .exchange }) {
            calendar.source = writable
        } else {
            throw CalendarStoreError.noWritableSource
        }

        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    private func apply(plan: CalendarEventPlan, to event: EKEvent, calendar: EKCalendar) -> Bool {
        var changed = false
        if event.calendar?.calendarIdentifier != calendar.calendarIdentifier {
            event.calendar = calendar
            changed = true
        }
        if event.title != plan.title {
            event.title = plan.title
            changed = true
        }
        if event.startDate != plan.startDate {
            event.startDate = plan.startDate
            changed = true
        }
        if event.endDate != plan.endDate {
            event.endDate = plan.endDate
            changed = true
        }
        if event.isAllDay {
            event.isAllDay = false
            changed = true
        }
        if event.notes != plan.fullNotes {
            event.notes = plan.fullNotes
            changed = true
        }

        let existingOffset = event.alarms?.first?.relativeOffset
        let hasMultipleAlarms = (event.alarms?.count ?? 0) > 1
        if let desiredOffset = plan.alertOffsetSeconds {
            if existingOffset != desiredOffset || hasMultipleAlarms {
                event.alarms = [EKAlarm(relativeOffset: desiredOffset)]
                changed = true
            }
        } else if existingOffset != nil {
            event.alarms = nil
            changed = true
        }

        return changed
    }

    static func extractKey(from notes: String?) -> String? {
        guard let notes,
              let range = notes.range(of: markerPrefix),
              let endRange = notes[range.upperBound...].firstIndex(of: "]") else {
            return nil
        }
        let key = String(notes[range.upperBound..<endRange])
        return key.isEmpty ? nil : key
    }
}
