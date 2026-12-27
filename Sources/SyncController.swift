import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class SyncController: ObservableObject {
    @Published var settings: AppSettings {
        didSet {
            settings.save()
            if oldValue.showInMenuBar != settings.showInMenuBar || oldValue.menuClickAction != settings.menuClickAction {
                onMenuBarConfigChanged?()
            }
            if oldValue.calendarName != settings.calendarName {
                existingCalendarSource = calendarStore.existingCalendarLocation(named: settings.calendarName)
            }
        }
    }
    var onMenuBarConfigChanged: (() -> Void)?
    var onRestoreFocusAfterPrompt: (() -> Void)?
    @Published var cliAvailable: Bool = false
    @Published var hooksInstalled: Bool = false
    @Published var hasCalendarAccess: Bool = false
    @Published var calendarAccessDenied: Bool = false
    @Published var isSyncing: Bool = false
    @Published var lastSyncDate: Date?
    @Published var lastStatusMessage: String = "Ready"
    @Published var lastError: String?
    @Published var availableSources: [CalendarSourceOption] = []
    @Published var existingCalendarSource: String?
    @Published var launchAtLogin: Bool = false
    @Published var loginRequiresApproval: Bool = false

    private let calendarStore = CalendarStore()
    nonisolated(unsafe) private var notificationObserver: NSObjectProtocol?
    private var pendingHookDrain = false

    init() {
        self.settings = AppSettings.load()
        refreshStatuses()
        startHookListener()
        Task {
            await drainHookInbox()
        }
    }

    deinit {
        if let observer = notificationObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    var enabledKinds: Set<PlannedEventKind> {
        var set: Set<PlannedEventKind> = []
        if settings.includeShortWindowBlocks { set.insert(.windowBlock) }
        if settings.includeShortResetMarkers || settings.includeLongResetMarkers { set.insert(.resetMarker) }
        return set
    }

    func refreshStatuses(includeSources: Bool = true) {
        cliAvailable = CodexBarBridge.findCLI() != nil
        hooksInstalled = CodexBarBridge.isHookInstalled()
        hasCalendarAccess = calendarStore.hasFullAccess
        calendarAccessDenied = !calendarStore.hasFullAccess && calendarStore.isDeniedOrRestricted
        if includeSources {
            availableSources = calendarStore.availableWritableSources()
            existingCalendarSource = calendarStore.existingCalendarLocation(named: settings.calendarName)
        }
        if #available(macOS 13.0, *) {
            let status = SMAppService.mainApp.status
            launchAtLogin = status == .enabled || status == .requiresApproval
            loginRequiresApproval = status == .requiresApproval
        }
    }

    func openCalendarPrivacySettings() {
        calendarStore.openPrivacySettings()
    }

    func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        lastError = nil
        lastStatusMessage = "Fetching from CodexBarCLI…"

        defer {
            isSyncing = false
            refreshStatuses()
            if pendingHookDrain {
                pendingHookDrain = false
                Task { await self.drainHookInbox() }
            }
        }

        do {
            let hadAccess = calendarStore.hasFullAccess
            try await calendarStore.requestAccess()
            hasCalendarAccess = true
            calendarAccessDenied = false
            if !hadAccess {
                onRestoreFocusAfterPrompt?()
            }

            let windows = try await CodexBarBridge.fetchUsageWindows()
            if windows.isEmpty {
                lastStatusMessage = "No quota windows with reset times returned (kept existing events)"
                return
            }
            let plans = EventPlanner.planEvents(for: windows, settings: settings)
            let summary = try calendarStore.sync(
                plans: plans,
                calendarName: settings.calendarName,
                preferredSourceID: settings.preferredSourceID,
                isFullSnapshot: true,
                enabledKinds: enabledKinds,
                removeEndedEvents: settings.removeEndedEvents
            )
            lastSyncDate = Date()
            lastStatusMessage = "Synced \(plans.count) event(s) (+\(summary.created) ~\(summary.updated) -\(summary.removed))"
        } catch {
            lastError = error.localizedDescription
            lastStatusMessage = "Sync failed"
        }
    }

    func requestCalendarPermission() async {
        lastError = nil
        do {
            try await calendarStore.requestAccess()
            refreshStatuses()
            lastStatusMessage = "Calendar access granted"
        } catch {
            lastError = error.localizedDescription
            refreshStatuses()
        }
        onRestoreFocusAfterPrompt?()
    }

    func installHookRules() {
        lastError = nil
        do {
            let url = try CodexBarBridge.installHookRules()
            hooksInstalled = CodexBarBridge.isHookInstalled()
            lastStatusMessage = "Hook rules installed in \(url.lastPathComponent)"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearSyncedEvents() async {
        lastError = nil
        do {
            try await calendarStore.requestAccess()
            let removed = try calendarStore.clearManagedEvents(calendarName: settings.calendarName)
            lastStatusMessage = "Removed \(removed) synced event(s)"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                let status = SMAppService.mainApp.status
                launchAtLogin = status == .enabled || status == .requiresApproval
                loginRequiresApproval = status == .requiresApproval
            } catch {
                lastError = "Launch at Login failed: \(error.localizedDescription)"
            }
        }
    }

    func openLoginItemsSettings() {
        if #available(macOS 13.0, *) {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func startHookListener() {
        notificationObserver = DistributedNotificationCenter.default().addObserver(
            forName: CodexBarPaths.hookNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.drainHookInbox()
            }
        }
    }

    func drainHookInbox() async {
        guard !isSyncing else {
            pendingHookDrain = true
            return
        }
        let fm = FileManager.default
        let inbox = CodexBarPaths.inboxDirectory
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inbox.path)
        guard let files = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }),
              !files.isEmpty else {
            return
        }

        guard calendarStore.hasFullAccess else {
            lastStatusMessage = "Hook event waiting — grant Calendar access"
            return
        }

        var processed = 0
        for file in files {
            defer { try? fm.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file),
                  let windows = try? CodexBarPayloadParser.parse(data: data),
                  !windows.isEmpty else {
                continue
            }
            let plans = EventPlanner.planEvents(for: windows, settings: settings)
            do {
                _ = try calendarStore.sync(
                    plans: plans,
                    calendarName: settings.calendarName,
                    preferredSourceID: settings.preferredSourceID,
                    isFullSnapshot: false,
                    enabledKinds: enabledKinds,
                    removeEndedEvents: settings.removeEndedEvents
                )
                processed += 1
            } catch {
                lastError = error.localizedDescription
            }
        }

        if processed > 0 {
            lastSyncDate = Date()
            lastStatusMessage = "Updated from \(processed) hook event(s)"
        }
    }
}
