import Foundation

// Tiny helper binary invoked directly by CodexBar's `Settings -> Hooks` rules.
// It performs ZERO EventKit calls so Calendar TCC permission stays owned by CodexBarCalendar.app.
@main
struct CodexBarCalendarHook {
    private static let maxPayloadBytes = 1_048_576

    static func main() {
        let stdinData = FileHandle.standardInput.readData(ofLength: maxPayloadBytes)
        let payloadData: Data

        if !stdinData.isEmpty, (try? JSONSerialization.jsonObject(with: stdinData)) != nil {
            payloadData = stdinData
        } else if let envPayload = payloadFromEnvironment() {
            payloadData = envPayload
        } else {
            return
        }

        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDir = base.appendingPathComponent("CodexBarCalendar", isDirectory: true)
        let inbox = appDir.appendingPathComponent("inbox", isDirectory: true)

        do {
            try fm.createDirectory(at: inbox, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: appDir.path)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inbox.path)

            let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).json"
            let destination = inbox.appendingPathComponent(name)
            try payloadData.write(to: destination, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)

            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("local.anurag.CodexBarCalendar.hookReceived"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        } catch {
            let msg = "CodexBarCalendarHook error: \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(msg.utf8))
            exit(1)
        }
    }

    private static func payloadFromEnvironment() -> Data? {
        let env = ProcessInfo.processInfo.environment
        guard let provider = env["CODEXBAR_PROVIDER"], !provider.isEmpty else {
            return nil
        }
        var dict: [String: Any] = ["provider": provider]
        let mapping: [(String, String)] = [
            ("CODEXBAR_EVENT", "event"),
            ("CODEXBAR_RESET_AT", "resetAt"),
            ("CODEXBAR_WINDOW_MINUTES", "windowMinutes"),
            ("CODEXBAR_USAGE_PERCENT", "usagePercent"),
            ("CODEXBAR_SECONDARY_RESET_AT", "secondaryResetAt"),
            ("CODEXBAR_SECONDARY_WINDOW_MINUTES", "secondaryWindowMinutes"),
            ("CODEXBAR_SECONDARY_USAGE_PERCENT", "secondaryUsagePercent"),
            ("CODEXBAR_TIMESTAMP", "timestamp")
        ]
        for (envKey, jsonKey) in mapping {
            if let value = env[envKey], !value.isEmpty {
                dict[jsonKey] = value
            }
        }
        return try? JSONSerialization.data(withJSONObject: dict)
    }
}
