import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let tabs = NSTabViewController()
    private let window: NSWindow
    nonisolated(unsafe) private var localKeyMonitor: Any?

    init(controller: SyncController) {
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []

        let items: [(title: String, symbol: String, view: AnyView)] = [
            ("General", "gearshape", AnyView(GeneralSettingsTab(controller: controller))),
            ("Calendar", "calendar", AnyView(CalendarSettingsTab(controller: controller))),
            ("Hooks", "arrow.triangle.2.circlepath", AnyView(HooksSettingsTab(controller: controller)))
        ]

        for entry in items {
            let host = NSHostingController(rootView: entry.view.frame(width: 470, height: 390))
            host.title = entry.title
            let item = NSTabViewItem(viewController: host)
            item.label = entry.title
            item.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: entry.title)
            tabs.addTabViewItem(item)
        }

        window = NSWindow(contentViewController: tabs)
        super.init()
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 470, height: 390))
        window.delegate = self
        window.center()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isVisible, self.window.isKeyWindow, self.window.attachedSheet == nil else {
                return event
            }
            let isCmdW = event.keyCode == 13 && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            let isEscape = event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            if isCmdW || isEscape {
                self.window.performClose(nil)
                return nil
            }
            return event
        }
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct GeneralSettingsTab: View {
    @ObservedObject var controller: SyncController
    @State private var showClearConfirmation = false

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("CodexBar CLI") {
                    statusLabel(
                        ok: controller.cliAvailable,
                        text: controller.cliAvailable ? "Ready" : "Not found"
                    )
                }

                LabeledContent("Calendar Access") {
                    if controller.hasCalendarAccess {
                        statusLabel(ok: true, text: "Full Access")
                    } else if controller.calendarAccessDenied {
                        HStack(spacing: 8) {
                            statusLabel(ok: false, text: "Denied")
                            Button("Open Settings…") {
                                controller.openCalendarPrivacySettings()
                            }
                        }
                    } else {
                        Button("Grant Access…") {
                            Task { await controller.requestCalendarPermission() }
                        }
                    }
                }

                LabeledContent("Last Sync") {
                    if let lastSync = controller.lastSyncDate {
                        Text(lastSync, style: .relative)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Never")
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = controller.lastError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Startup") {
                Toggle("Open at Login", isOn: Binding(
                    get: { controller.launchAtLogin },
                    set: { controller.toggleLaunchAtLogin($0) }
                ))
                if controller.loginRequiresApproval {
                    Button("Review Login Items…") {
                        controller.openLoginItemsSettings()
                    }
                }
            }

            Section {
                LabeledContent("Show in Finder") {
                    HStack(spacing: 8) {
                        Button("CodexBar Config") {
                            NSWorkspace.shared.activateFileViewerSelecting([CodexBarPaths.codexBarConfigURL])
                        }
                        .help(CodexBarPaths.codexBarConfigURL.path)

                        Button("Hook Helper") {
                            NSWorkspace.shared.activateFileViewerSelecting([CodexBarPaths.hookExecutableURL])
                        }
                        .help(CodexBarPaths.hookExecutableURL.path)
                    }
                }

                LabeledContent("Synced Events") {
                    Button("Remove All…", role: .destructive) {
                        showClearConfirmation = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear { controller.refreshStatuses() }
        .confirmationDialog(
            "Remove all synced events from “\(controller.settings.calendarName)”?",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Synced Events", role: .destructive) {
                Task { await controller.clearSyncedEvents() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only events tagged by CodexBar Calendar will be removed. Your personal calendars will not be touched.")
        }
    }
}

private struct CalendarSettingsTab: View {
    @ObservedObject var controller: SyncController

    var body: some View {
        Form {
            Section {
                TextField("Target Calendar", text: $controller.settings.calendarName)
            } header: {
                Text("Destination")
            } footer: {
                Text("Events are placed in a separate toggleable calendar in Apple Calendar.app (default: CodexBar Quotas). Your primary calendar is never modified.")
            }

            Section {
                Toggle("5h / Short Window Blocks", isOn: $controller.settings.includeShortWindowBlocks)
                Toggle("Short-Window Reset Markers", isOn: $controller.settings.includeShortResetMarkers)
                Toggle("Weekly / Long Reset Markers", isOn: $controller.settings.includeLongResetMarkers)
            } header: {
                Text("Events")
            }

            Section {
                Toggle("Alert at Reset Time", isOn: $controller.settings.addAlertAtReset)
                Toggle("Remove Past Events Automatically", isOn: $controller.settings.removeEndedEvents)
            } footer: {
                Text("Rolling windows update in place instead of duplicating. Enabling auto-remove clears any ended quota events on the next sync.")
            }

            Section {
                HStack {
                    Button("Open Calendar") {
                        if let url = URL(string: "ical://") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Spacer()
                    Button("Sync Now") {
                        Task { await controller.syncNow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.isSyncing || !controller.cliAvailable)
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}

private struct HooksSettingsTab: View {
    @ObservedObject var controller: SyncController

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    statusLabel(
                        ok: controller.hooksInstalled,
                        text: controller.hooksInstalled ? "Installed" : "Not installed"
                    )
                }

                LabeledContent("Events") {
                    Text("usage_updated, quota_reset, quota_reached")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("CodexBar Hooks")
            } footer: {
                Text("Hooks let CodexBar push updates straight to this app with zero polling. Installing backs up config.json to config.json.bak first.")
            }

            Section {
                HStack {
                    Button(controller.hooksInstalled ? "Update Hook Rules" : "Install Hook Rules") {
                        controller.installHookRules()
                    }
                    .disabled(!controller.cliAvailable)

                    Button("Copy Hook JSON") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(CodexBarBridge.sampleHookRulesJSON(), forType: .string)
                        controller.lastStatusMessage = "Hook JSON copied to clipboard"
                    }

                    Spacer()
                }
            }

            Section {
                LabeledContent("Relay Helper") {
                    Text(CodexBarPaths.hookExecutableURL.lastPathComponent)
                        .foregroundStyle(.secondary)
                }
                Text("CodexBar calls the bundled relay helper instead of EventKit directly, so Calendar permission stays owned by CodexBar Calendar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear { controller.refreshStatuses() }
    }
}

private func statusLabel(ok: Bool, text: String) -> some View {
    HStack(spacing: 5) {
        Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(ok ? .green : .secondary)
        Text(text)
            .foregroundStyle(ok ? .primary : .secondary)
    }
    .font(.callout)
}
