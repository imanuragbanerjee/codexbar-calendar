import AppKit
import Foundation

@main
struct CodexBarCalendarMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--dry-run") {
            runDryRun(args: args)
            exit(0)
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }

    private static func runDryRun(args: [String]) {
        let settings = AppSettings.load()
        do {
            let windows: [QuotaWindow]
            if let fileIndex = args.firstIndex(of: "--file"), fileIndex + 1 < args.count {
                let url = URL(fileURLWithPath: args[fileIndex + 1])
                let data = try Data(contentsOf: url)
                windows = try CodexBarPayloadParser.parse(data: data)
            } else {
                guard let cli = CodexBarBridge.findCLI() else {
                    throw CodexBarBridgeError.cliNotFound
                }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: cli)
                process.arguments = ["usage", "--format", "json"]
                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                try process.run()
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let errData = err.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    let msg = String(data: errData, encoding: .utf8) ?? String(data: data, encoding: .utf8) ?? ""
                    throw CodexBarBridgeError.processFailed(status: process.terminationStatus, message: msg)
                }
                windows = try CodexBarPayloadParser.parse(data: data)
            }

            let plans = EventPlanner.planEvents(for: windows, settings: settings)
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short

            print("Calendar: \(settings.calendarName)")
            print("Planned events: \(plans.count)\n")
            for plan in plans {
                print("• \(plan.title)")
                print("  When: \(formatter.string(from: plan.startDate)) → \(formatter.string(from: plan.endDate))")
                print("  Key:  \(plan.key)")
                if plan.addAlertAtStart {
                    print("  Alert: At start")
                }
                print("")
            }
        } catch {
            FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = SyncController()
    private var statusItem: NSStatusItem?
    private var settingsController: SettingsWindowController?
    private let statusMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        statusMenu.delegate = self

        controller.onMenuBarConfigChanged = { [weak self] in
            self?.applyStatusItemVisibility()
        }
        controller.onRestoreFocusAfterPrompt = { [weak self] in
            self?.settingsController?.bringToFrontIfVisible()
        }
        applyStatusItemVisibility()
    }

    // Reopening the app (from Spotlight, Finder, or Launchpad) brings Settings forward.
    // Essential when "Show in menu bar" is set to "None".
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func applyStatusItemVisibility() {
        if controller.settings.showInMenuBar {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                if let button = item.button {
                    button.image = Self.makeMenuBarIcon()
                    button.image?.accessibilityDescription = "CodexBar Calendar"
                    button.toolTip = "CodexBar Calendar"
                }
                statusItem = item
            }

            if let item = statusItem, let button = item.button {
                switch controller.settings.menuClickAction {
                case .showMenu:
                    item.menu = statusMenu
                    button.target = nil
                    button.action = nil
                case .syncNow:
                    item.menu = nil
                    button.target = self
                    button.action = #selector(statusItemClicked(_:))
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                }
            }
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            menuNeedsUpdate(statusMenu)
            statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        } else {
            syncNow()
        }
    }

    // Distinct custom template icon (quota arc + reset dot + single window bar)
    private static func makeMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 6.8

            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 55, endAngle: -215, clockwise: true)
            arc.lineWidth = 1.65
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            arc.stroke()

            let dotRadius: CGFloat = 1.75
            let dot = NSBezierPath(
                ovalIn: NSRect(
                    x: center.x - dotRadius,
                    y: center.y + radius - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                )
            )
            NSColor.black.setFill()
            dot.fill()

            let bar = NSBezierPath(
                roundedRect: NSRect(x: center.x - 3.6, y: center.y - 1.1, width: 7.2, height: 2.2),
                xRadius: 1.1,
                yRadius: 1.1
            )
            NSColor.black.setFill()
            bar.fill()

            return true
        }
        image.isTemplate = true
        return image
    }

    // Minimal main menu so standard Edit shortcuts (Cmd+C/V/A/X) work inside Settings text fields.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(.separator())
        let quitItem = appMenu.addItem(withTitle: "Quit CodexBar Calendar", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        controller.refreshStatuses()
        menu.removeAllItems()

        let statusLine = NSMenuItem(title: summaryText(), action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        menu.addItem(.separator())

        if !controller.hasCalendarAccess {
            if controller.calendarAccessDenied {
                addItem(to: menu, title: "Open Calendar Privacy Settings…", action: #selector(openPrivacy))
            } else {
                addItem(to: menu, title: "Grant Calendar Access…", action: #selector(grantCalendar))
            }
        }

        let syncTitle = controller.isSyncing ? "Syncing…" : "Sync Now"
        let syncItem = addItem(to: menu, title: syncTitle, action: #selector(syncNow), key: "r")
        syncItem.isEnabled = controller.cliAvailable && !controller.isSyncing

        addItem(to: menu, title: "Open Calendar", action: #selector(openCalendar))

        menu.addItem(.separator())

        addItem(to: menu, title: "Settings…", action: #selector(openSettings), key: ",")

        menu.addItem(.separator())

        addItem(to: menu, title: "Quit CodexBar Calendar", action: #selector(quit), key: "q")
    }

    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func summaryText() -> String {
        if !controller.cliAvailable {
            return "CodexBarCLI not found"
        }
        if !controller.hasCalendarAccess {
            return controller.calendarAccessDenied ? "Calendar access denied" : "Calendar access needed"
        }
        if let lastSync = controller.lastSyncDate {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .abbreviated
            let rel = formatter.localizedString(for: lastSync, relativeTo: Date())
            return "Updated \(rel) · \(controller.settings.calendarName)"
        }
        return controller.lastStatusMessage
    }

    @objc private func syncNow() {
        Task { await controller.syncNow() }
    }

    @objc private func grantCalendar() {
        Task { await controller.requestCalendarPermission() }
    }

    @objc private func openPrivacy() {
        controller.openCalendarPrivacySettings()
    }

    @objc private func openCalendar() {
        if let url = URL(string: "ical://") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(controller: controller)
        }
        settingsController?.show()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
