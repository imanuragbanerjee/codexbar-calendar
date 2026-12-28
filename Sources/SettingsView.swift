import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    nonisolated(unsafe) private var localKeyMonitor: Any?

    init(controller: SyncController, updater: AppUpdater) {
        let rootView = SettingsShellView(controller: controller, updater: updater)
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        window = NSWindow(contentViewController: host)
        super.init()

        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 680, height: 530))
        window.delegate = self
        window.center()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isVisible, self.window.isKeyWindow, self.window.attachedSheet == nil else {
                return event
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isCmdW = event.keyCode == 13 && mods == .command
            let isEscape = event.keyCode == 53 && mods.isEmpty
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
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func bringToFrontIfVisible() {
        guard window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            if NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case calendar
    case automation
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .calendar: "Calendar"
        case .automation: "Automation"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .calendar: "calendar"
        case .automation: "bolt.horizontal.fill"
        case .about: "info.circle.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: Color(nsColor: .systemGray)
        case .calendar: Color(nsColor: .systemTeal)
        case .automation: Color(nsColor: .systemPurple)
        case .about: Color(nsColor: .systemBlue)
        }
    }
}

struct SettingsShellView: View {
    @ObservedObject var controller: SyncController
    @ObservedObject var updater: AppUpdater
    @State private var selection: SettingsPane

    init(controller: SyncController, updater: AppUpdater, initialSelection: SettingsPane = .general) {
        self.controller = controller
        self.updater = updater
        self._selection = State(initialValue: initialSelection)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onAppear {
            controller.refreshStatuses()
        }
    }

    private var sidebar: some View {
        ZStack {
            VisualEffectBackdrop(material: .sidebar, blendingMode: .behindWindow)

            VStack(alignment: .leading, spacing: 14) {
                sidebarItem(.general)

                VStack(alignment: .leading, spacing: 2) {
                    sectionHeader("Settings")
                    sidebarItem(.calendar)
                    sidebarItem(.automation)
                }

                VStack(alignment: .leading, spacing: 2) {
                    sectionHeader("CodexBar Calendar")
                    sidebarItem(.about)
                }

                Spacer()
            }
            .padding(.top, 46)
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .frame(width: 210)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 3)
    }

    private func sidebarItem(_ pane: SettingsPane) -> some View {
        let isSelected = selection == pane
        return Button {
            selection = pane
        } label: {
            HStack(spacing: 9) {
                iconBadge(symbol: pane.symbol, color: pane.badgeColor, size: 22)
                Text(pane.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.11) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                iconBadge(symbol: selection.symbol, color: selection.badgeColor, size: 24)
                Text(selection.title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                if controller.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 10)

            switch selection {
            case .general:
                GeneralPaneView(controller: controller)
            case .calendar:
                CalendarPaneView(controller: controller)
            case .automation:
                AutomationPaneView(controller: controller)
            case .about:
                AboutPaneView(updater: updater)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct GeneralPaneView: View {
    @ObservedObject var controller: SyncController

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { controller.launchAtLogin },
                    set: { controller.toggleLaunchAtLogin($0) }
                ))
                if controller.loginRequiresApproval {
                    Button("Review Login Items…") {
                        controller.openLoginItemsSettings()
                    }
                }

                Toggle("Show in menu bar", isOn: $controller.settings.showInMenuBar)

                Picker("When clicking menu bar icon", selection: $controller.settings.menuClickAction) {
                    ForEach(MenuBarClickAction.allCases, id: \.self) { action in
                        Text(action.title).tag(action)
                    }
                }
                .disabled(!controller.settings.showInMenuBar)
            } footer: {
                if !controller.settings.showInMenuBar {
                    Text("When hidden, reopen CodexBar Calendar from Spotlight or Finder to bring Settings to the foreground.")
                }
            }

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
                        Text(lastSyncFormatted(lastSync, source: controller.lastSyncSource))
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

            Section {
                HStack {
                    Button("Open Calendar") {
                        if let url = URL(string: "ical://") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Spacer()
                    Button(controller.isSyncing ? "Syncing…" : "Sync Now") {
                        Task { await controller.syncNow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.isSyncing || !controller.cliAvailable)
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollContentBackground(.hidden)
    }
}

private struct CalendarPaneView: View {
    @ObservedObject var controller: SyncController
    @State private var showClearConfirmation = false

    var body: some View {
        Form {
            Section {
                TextField("Target Calendar", text: $controller.settings.calendarName)
                if !controller.availableSources.isEmpty {
                    let localSources = controller.availableSources.filter(\.isLocal)
                    let cloudSources = controller.availableSources.filter { !$0.isLocal }
                    Picker("Account", selection: $controller.settings.preferredSourceID) {
                        Text("Default").tag("")
                        if !localSources.isEmpty {
                            Section("On My Mac") {
                                ForEach(localSources) { source in
                                    Text(source.displayLabel).tag(source.id)
                                }
                            }
                        }
                        if !cloudSources.isEmpty {
                            Section("Accounts") {
                                ForEach(cloudSources) { source in
                                    Text(source.displayLabel).tag(source.id)
                                }
                            }
                        }
                    }
                }
                if let location = controller.existingCalendarSource {
                    LabeledContent("Current Location") {
                        Text(location)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Destination")
            } footer: {
                Text("Follows Calendar.app’s default account so alerts sync across your devices. Subscribed and read-only feeds are hidden.")
            }

            Section("Events") {
                Toggle("5h / Short Window Blocks", isOn: $controller.settings.includeShortWindowBlocks)
                Toggle("Short-Window Reset Markers", isOn: $controller.settings.includeShortResetMarkers)
                Toggle("Weekly / Long Reset Markers", isOn: $controller.settings.includeLongResetMarkers)
            }

            Section {
                Toggle("Alert at Reset Time", isOn: $controller.settings.addAlertAtReset)
                if controller.settings.addAlertAtReset {
                    Picker("Notify", selection: $controller.settings.alertMinutesBefore) {
                        Text("At reset time").tag(0)
                        Text("5 minutes before").tag(5)
                        Text("10 minutes before").tag(10)
                        Text("15 minutes before").tag(15)
                        Text("30 minutes before").tag(30)
                        Text("1 hour before").tag(60)
                    }
                }
                Toggle("Remove Past Events Automatically", isOn: $controller.settings.removeEndedEvents)
            } footer: {
                Text("Calendar.app sends the notification using the alert set on each reset event. Rolling windows update in place instead of duplicating.")
            }

            Section {
                LabeledContent("Synced Events") {
                    Button("Remove All…", role: .destructive) {
                        showClearConfirmation = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollContentBackground(.hidden)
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

private struct AutomationPaneView: View {
    @ObservedObject var controller: SyncController

    var body: some View {
        Form {
            Section {
                LabeledContent("Hook Rules") {
                    statusLabel(
                        ok: controller.hooksInstalled,
                        text: controller.hooksInstalled ? "Installed" : "Not installed"
                    )
                }

                LabeledContent("Events") {
                    HStack(spacing: 4) {
                        ForEach(["usage_updated", "quota_reset", "quota_reached"], id: \.self) { name in
                            Text(name)
                                .font(.system(size: 11, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.primary.opacity(0.08))
                                )
                        }
                    }
                }

                HStack {
                    Button("Copy Hook JSON") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(CodexBarBridge.sampleHookRulesJSON(), forType: .string)
                        controller.lastStatusMessage = "Hook JSON copied to clipboard"
                    }

                    Spacer()

                    if controller.hooksInstalled {
                        Button("Update Hook Rules") {
                            controller.installHookRules()
                        }
                        .disabled(!controller.cliAvailable)
                    } else {
                        Button("Install Hook Rules") {
                            controller.installHookRules()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!controller.cliAvailable)
                    }
                }
            } header: {
                Text("CodexBar Hooks")
            } footer: {
                Text("Hooks push updates straight from CodexBar with zero polling. Installing backs up config.json to config.json.bak first.")
            }

            Section {
                LabeledContent {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([CodexBarPaths.hookExecutableURL])
                    }
                    .help(CodexBarPaths.hookExecutableURL.path)
                } label: {
                    Text("Relay Helper")
                    Text(CodexBarPaths.hookExecutableURL.lastPathComponent)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Called by CodexBar when hooks fire. Forwards updates to this app so only CodexBar Calendar requests Calendar access.")
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollContentBackground(.hidden)
    }
}

private struct AboutPaneView: View {
    @ObservedObject var updater: AppUpdater

    private var versionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 56, height: 56)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("CodexBar Calendar")
                            .font(.headline)
                        Text("Version \(versionString)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("Syncs CodexBar quota windows and resets into Apple Calendar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Updates") {
                if updater.isConfigured {
                    Toggle("Check automatically", isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }
                    ))
                    LabeledContent("Sparkle Updater") {
                        Button("Check for Updates…") {
                            updater.checkForUpdates()
                        }
                    }
                } else {
                    LabeledContent("Sparkle Updater") {
                        Text("Enabled in signed releases")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Project") {
                LabeledContent("License", value: "MIT")
                LabeledContent("Repository") {
                    Link("GitHub", destination: URL(string: "https://github.com/imanuragbanerjee/codexbar-calendar")!)
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollContentBackground(.hidden)
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

private func iconBadge(symbol: String, color: Color, size: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        .fill(color.gradient)
        .frame(width: size, height: size)
        .overlay(
            Image(systemName: symbol)
                .font(.system(size: size * 0.54, weight: .semibold))
                .foregroundStyle(.white)
        )
}

private func lastSyncFormatted(_ date: Date, source: String?) -> String {
    let formatter = DateFormatter()
    formatter.doesRelativeDateFormatting = true
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    let timeText = formatter.string(from: date)
    if let source, !source.isEmpty {
        return "\(timeText) · \(source)"
    }
    return timeText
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
