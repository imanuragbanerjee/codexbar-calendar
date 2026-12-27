import AppKit
import SwiftUI

// Renders clean 2x Retina screenshots of the Settings window panes without needing Screen Recording permission.
@main
struct ScreenshotRenderer {
    @MainActor
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let controller = SyncController()
        controller.cliAvailable = true
        controller.hasCalendarAccess = true
        controller.calendarAccessDenied = false
        controller.hooksInstalled = true
        controller.lastSyncDate = Date().addingTimeInterval(-120)
        controller.lastStatusMessage = "Synced 4 event(s)"
        controller.launchAtLogin = true
        controller.settings = AppSettings()
        controller.settings.addAlertAtReset = true
        controller.settings.alertMinutesBefore = 10

        let captures: [(pane: SettingsPane, file: String)] = [
            (.general, "settings-general.png"),
            (.calendar, "settings-calendar.png"),
            (.automation, "settings-automation.png")
        ]

        let updater = AppUpdater()
        for capture in captures {
            let view = SettingsShellView(controller: controller, updater: updater, initialSelection: capture.pane)
                .environment(\.colorScheme, .dark)
                .environment(\.controlActiveState, .key)
            let host = NSHostingController(rootView: view)
            host.sizingOptions = []

            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 530),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.appearance = NSAppearance(named: .darkAqua)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.contentViewController = host
            window.setContentSize(NSSize(width: 680, height: 530))

            guard let contentView = window.contentView else { continue }
            contentView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            controller.cliAvailable = true
            controller.hasCalendarAccess = true
            controller.calendarAccessDenied = false
            controller.hooksInstalled = true
            controller.launchAtLogin = true
            controller.lastSyncDate = Date().addingTimeInterval(-120)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            contentView.layoutSubtreeIfNeeded()

            let bounds = contentView.bounds
            let scale: CGFloat = 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(bounds.width * scale),
                pixelsHigh: Int(bounds.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = bounds.size
            contentView.cacheDisplay(in: bounds, to: rep)

            guard let png = rep.representation(using: .png, properties: [:]) else { continue }
            let dest = outDir.appendingPathComponent(capture.file)
            try png.write(to: dest)
            print("Saved \(dest.path)")
        }
    }
}
