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
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CodexBarCalendarHook")
    }
}

enum CodexBarBridge {
    private static let hookRules: [(id: String, event: String)] = [
        ("codexbar-calendar-usage-updated", "usage_updated"),
        ("codexbar-calendar-quota-reset", "quota_reset"),
        ("codexbar-calendar-quota-reached", "quota_reached")
    ]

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

    static func fetchUsageResultSync() throws -> ParseResult {
        guard let cli = findCLI() else {
            throw CodexBarBridgeError.cliNotFound
        }
        let outcome = try runProcessSync(executable: cli, arguments: ["usage", "--format", "json"])
        if let parsed = try? CodexBarPayloadParser.parseWithWarnings(data: outcome.stdout),
           !parsed.windows.isEmpty {
            return parsed
        }
        if outcome.status != 0 {
            let msg = String(data: outcome.stderr, encoding: .utf8)
                ?? String(data: outcome.stdout, encoding: .utf8)
                ?? ""
            throw CodexBarBridgeError.processFailed(status: outcome.status, message: msg)
        }
        return try CodexBarPayloadParser.parseWithWarnings(data: outcome.stdout)
    }

    static func fetchUsageWindowsSync() throws -> [QuotaWindow] {
        try fetchUsageResultSync().windows
    }

    static func fetchUsageResult() async throws -> ParseResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try fetchUsageResultSync())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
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
        try fm.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)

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
        let ourIDs = Set(hookRules.map(\.id))

        // Replace older copies of our own rules while preserving all user rules.
        events.removeAll { item in
            guard let id = item["id"] as? String else { return false }
            return ourIDs.contains(id)
        }
        events.append(contentsOf: makeRuleDictionaries(executable: CodexBarPaths.hookExecutableURL.path))

        hooks["enabled"] = true
        hooks["events"] = events
        root["hooks"] = hooks

        let output = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try output.write(to: configURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        return configURL
    }

    static func sampleHookRulesJSON() -> String {
        let payload: [String: Any] = [
            "enabled": true,
            "events": makeRuleDictionaries(executable: CodexBarPaths.hookExecutableURL.path)
        ]
        let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private static func makeRuleDictionaries(executable: String) -> [[String: Any]] {
        hookRules.map { rule in
            [
                "id": rule.id,
                "enabled": true,
                "event": rule.event,
                "executable": executable,
                "arguments": [],
                "timeoutSeconds": 10
            ]
        }
    }

    private struct ProcessOutcome {
        let status: Int32
        let stdout: Data
        let stderr: Data
    }

    private static func runProcessSync(executable: String, arguments: [String]) throws -> ProcessOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        // Drain stdout and stderr concurrently to avoid pipe-buffer deadlocks.
        let group = DispatchGroup()
        var outData = Data()
        var errData = Data()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        return ProcessOutcome(status: process.terminationStatus, stdout: outData, stderr: errData)
    }
}
