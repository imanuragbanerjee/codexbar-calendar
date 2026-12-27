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
                windows = try CodexBarBridge.fetchUsageWindowsSync()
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
                if let offset = plan.alertOffsetSeconds {
                    let mins = Int((-offset / 60).rounded())
                    print("  Alert: \(mins == 0 ? "At reset" : "\(mins)m before reset")")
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
    private let updater = AppUpdater()
    private var statusItem: NSStatusItem?
    private var settingsController: SettingsWindowController?
    private let statusMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        statusMenu.showsStateColumn = false
        statusMenu.minimumWidth = 230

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
                case .openSettings, .syncNow:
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
        if NSApp.currentEvent?.type == .rightMouseUp, let item = statusItem {
            let menu = buildMenu()
            item.menu = menu
            sender.performClick(nil)
            item.menu = nil
        } else {
            switch controller.settings.menuClickAction {
            case .openSettings:
                openSettings()
            case .syncNow:
                syncNow()
            case .showMenu:
                break
            }
        }
    }

    // Monochrome template silhouette matching the Dock / About app icon:
    // quota ring sweeping clockwise from 12 o'clock (~72%), top reset dot, and clean inner bars.
    private static func makeMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 7.0

            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: -165, clockwise: true)
            arc.lineWidth = 1.65
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            arc.stroke()

            let dotRadius: CGFloat = 1.85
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

            let topBar = NSBezierPath(
                roundedRect: NSRect(x: center.x - 3.1, y: center.y + 0.65, width: 6.2, height: 1.8),
                xRadius: 0.9,
                yRadius: 0.9
            )
            NSColor.black.setFill()
            topBar.fill()

            let bottomBar = NSBezierPath(
                roundedRect: NSRect(x: center.x - 3.1, y: center.y - 2.35, width: 4.5, height: 1.8),
                xRadius: 0.9,
                yRadius: 0.9
            )
            bottomBar.fill()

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
        guard menu === statusMenu else { return }
        populate(menu)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.showsStateColumn = false
        menu.minimumWidth = 230
        populate(menu)
        return menu
    }

    private func populate(_ menu: NSMenu) {
        // Avoid EventKit source refreshes while opening the menu so it appears instantly with no shift.
        controller.refreshStatuses(includeSources: false)
        menu.removeAllItems()

        if !controller.cliAvailable {
            let missing = NSMenuItem(title: "CodexBarCLI not found", action: nil, keyEquivalent: "")
            missing.isEnabled = false
            menu.addItem(missing)
            menu.addItem(.separator())
        } else if !controller.hasCalendarAccess {
            if controller.calendarAccessDenied {
                addItem(to: menu, title: "Open Calendar Privacy Settings…", action: #selector(openPrivacy))
            } else {
                addItem(to: menu, title: "Grant Calendar Access…", action: #selector(grantCalendar))
            }
            menu.addItem(.separator())
        }

        addItem(to: menu, title: "Open Calendar", action: #selector(openCalendar))

        menu.addItem(.separator())

        addItem(to: menu, title: "Settings…", action: #selector(openSettings), key: ",")
        if updater.isConfigured {
            addItem(to: menu, title: "Check for Updates…", action: #selector(checkForUpdates))
        }

        menu.addItem(.separator())

        addItem(to: menu, title: "Quit CodexBar Calendar", action: #selector(quit), key: "q")
    }

    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = nil
        // macOS 27 auto-injects a gear icon on "Settings…"; keep all rows cleanly aligned as text-only.
        // Set via selector/KVC so older CI SDKs (e.g. macOS 15) still compile cleanly.
        if #available(macOS 27.0, *), item.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) {
            item.setValue(2, forKey: "preferredImageVisibility") // NSMenuItem.ImageVisibility.hidden
        }
        return item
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
            settingsController = SettingsWindowController(controller: controller, updater: updater)
        }
        settingsController?.show()
    }

    @objc private func checkForUpdates() {
        updater.checkForUpdates()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
