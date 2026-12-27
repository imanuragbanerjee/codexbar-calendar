import Foundation

enum CodexBarBridgeError: LocalizedError {
    case cliNotFound
    case processFailed(status: Int32, message: String)
    case configReadFailed(String)

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "CodexBarCLI not found. Expected /Applications/CodexBar.app/Contents/Helpers/CodexBarCLI or codexbar in PATH."
        case .processFailed(let status, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "CodexBarCLI exited with status \(status)."
                : "CodexBarCLI failed (\(status)): \(trimmed)"
        case .configReadFailed(let msg):
            return msg
        }
    }
}

enum CodexBarPaths {
    static let bundledCLI = "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI"
    static let hookNotificationName = Notification.Name("local.anurag.CodexBarCalendar.hookReceived")

    static var inboxDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("CodexBarCalendar/inbox", isDirectory: true)
    }

    static var codexBarConfigURL: URL {
        if let override = ProcessInfo.processInfo.environment["CODEXBAR_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], xdg.hasPrefix("/") {
            return URL(fileURLWithPath: xdg).appendingPathComponent("codexbar/config.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/codexbar/config.json")
    }

    static var hookExecutableURL: URL {
        let bundleURL = Bundle.main.bundleURL
        return bundleURL.appendingPathComponent("Contents/Helpers/CodexBarCalendarHook")
    }
}

enum CodexBarBridge {
    static func findCLI() -> String? {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: CodexBarPaths.bundledCLI) {
            return CodexBarPaths.bundledCLI
        }
        for candidate in ["/opt/homebrew/bin/codexbar", "/usr/local/bin/codexbar"] {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    static func fetchUsageWindows() async throws -> [QuotaWindow] {
        guard let cli = findCLI() else {
            throw CodexBarBridgeError.cliNotFound
        }
        let data = try await runProcess(executable: cli, arguments: ["usage", "--format", "json"])
        return try CodexBarPayloadParser.parse(data: data)
    }

    static func isHookInstalled() -> Bool {
        guard let data = try? Data(contentsOf: CodexBarPaths.codexBarConfigURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any],
              let enabled = hooks["enabled"] as? Bool, enabled,
              let events = hooks["events"] as? [[String: Any]] else {
            return false
        }
        let targetPath = CodexBarPaths.hookExecutableURL.path
        return events.contains { event in
            (event["enabled"] as? Bool ?? false) &&
            (event["executable"] as? String) == targetPath
        }
    }

    static func installHookRules() throws -> URL {
        let configURL = CodexBarPaths.codexBarConfigURL
        let fm = FileManager.default
        let dir = configURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var root: [String: Any] = ["version": 1]
        if fm.fileExists(atPath: configURL.path) {
            let existingData = try Data(contentsOf: configURL)
            guard let existing = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
                throw CodexBarBridgeError.configReadFailed("Existing CodexBar config is not a JSON object.")
            }
            root = existing
            let backupURL = configURL.appendingPathExtension("bak")
            try? fm.removeItem(at: backupURL)
            try fm.copyItem(at: configURL, to: backupURL)
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        var events = (hooks["events"] as? [[String: Any]]) ?? []
        let targetExecutable = CodexBarPaths.hookExecutableURL.path
        let desiredRules: [(id: String, event: String)] = [
            ("codexbar-calendar-usage-updated", "usage_updated"),
            ("codexbar-calendar-quota-reset", "quota_reset"),
            ("codexbar-calendar-quota-reached", "quota_reached")
        ]

        // Remove older versions of our own rules, preserving all user rules.
        let ourIDs = Set(desiredRules.map(\.id))
        events.removeAll { item in
            if let id = item["id"] as? String, ourIDs.contains(id) { return true }
            return false
        }

        for rule in desiredRules {
            events.append([
                "id": rule.id,
                "enabled": true,
                "event": rule.event,
                "executable": targetExecutable,
                "arguments": [],
                "timeoutSeconds": 10
            ])
        }

        hooks["enabled"] = true
        hooks["events"] = events
        root["hooks"] = hooks

        let output = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try output.write(to: configURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        return configURL
    }

    static func sampleHookRulesJSON() -> String {
        let executable = CodexBarPaths.hookExecutableURL.path
        let payload: [String: Any] = [
            "enabled": true,
            "events": [
                [
                    "id": "codexbar-calendar-usage-updated",
                    "enabled": true,
                    "event": "usage_updated",
                    "executable": executable,
                    "arguments": [],
                    "timeoutSeconds": 10
                ],
                [
                    "id": "codexbar-calendar-quota-reset",
                    "enabled": true,
                    "event": "quota_reset",
                    "executable": executable,
                    "arguments": [],
                    "timeoutSeconds": 10
                ],
                [
                    "id": "codexbar-calendar-quota-reached",
                    "enabled": true,
                    "event": "quota_reached",
                    "executable": executable,
                    "arguments": [],
                    "timeoutSeconds": 10
                ]
            ]
        ]
        let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private static func runProcess(executable: String, arguments: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    if process.terminationStatus == 0 {
                        continuation.resume(returning: outData)
                    } else {
                        let msg = String(data: errData, encoding: .utf8)
                            ?? String(data: outData, encoding: .utf8)
                            ?? ""
                        continuation.resume(throwing: CodexBarBridgeError.processFailed(
                            status: process.terminationStatus,
                            message: msg
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
