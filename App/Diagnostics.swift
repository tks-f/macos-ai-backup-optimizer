import Foundation

struct BackupDiagnostics {
    struct Status {
        let running: Bool
        let phase: String?
        let percent: Double?
        let changed: Date?

        init?(_ text: String) {
            guard let start = text.firstIndex(of: "{"),
                  let values = try? PropertyListSerialization.propertyList(
                    from: Data(text[start...].utf8), format: nil) as? [String: Any],
                  let flag = values["Running"] as? String, ["0", "1"].contains(flag) else { return nil }
            running = flag == "1"
            phase = values["BackupPhase"] as? String
            if running, let raw = values["Percent"] as? String, let value = Double(raw),
               (0...1).contains(value) { percent = value * 100 } else { percent = nil }
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
            changed = (values["DateOfStateChange"] as? String).flatMap { format.date(from: $0) }
        }
    }

    enum Finding: Equatable {
        case cleanup(Int), timeout, writeFailure, cancelled, writeRate(String), smallRate(String)
    }
    struct Event: Identifiable {
        let id: Int
        let time: String
        let finding: Finding
    }

    let status: Status?
    let events: [Event]?
    let checked = Date()

    // Keep only typed findings. Raw log messages can contain private paths.
    static func parse(_ data: Data) -> [Event] {
        var events = [Event]()
        for line in data.split(separator: 10) {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let message = row["eventMessage"] as? String,
                  let timestamp = row["timestamp"] as? String,
                  let time = timestamp.firstMatch(of: #/^[0-9-]+ (\d\d:\d\d:\d\d)/#)?.1 else { continue }
            let finding: Finding
            if message.hasPrefix("Found incomplete backups ready for deletion") {
                finding = .cleanup(message.matches(of: #/\d{4}-\d{2}-\d{2}-\d{6}\.interrupted/#).count)
            } else if message.hasPrefix("Backupd exiting because cancellation took too long") {
                finding = .cancelled
            } else if row["category"] as? String == "IOCheck" {
                if message.hasPrefix("Failed destination write test") {
                    finding = message.contains("Code=60 ") || message.contains("timed out") ? .timeout : .writeFailure
                } else if let rate = message.firstMatch(of: #/ at ([0-9.]+ [KMGT]?B\/s) to /#)?.1 {
                    if message.hasPrefix("Concurrently wrote") { finding = .smallRate(String(rate)) }
                    else if message.hasPrefix("Wrote 1 ") { finding = .writeRate(String(rate)) }
                    else { continue }
                } else { continue }
            } else { continue }
            events.append(Event(id: events.count, time: String(time), finding: finding))
        }
        return Array(events.suffix(16).reversed())
    }

    static func read() -> Self {
        let predicate = #"process == "backupd" AND subsystem == "com.apple.TimeMachine" AND (category == "IOCheck" OR category == "Cancellation" OR eventMessage BEGINSWITH "Found incomplete backups ready for deletion")"#
        let logs = try? Engine.run("/usr/bin/log", ["show", "--last", "3h", "--info", "--style", "ndjson",
                                                   "--predicate", predicate], timeout: 30)
        let status = try? Engine.run("/usr/bin/tmutil", ["status"], timeout: 10)
        return Self(status: status.flatMap { Status(String(decoding: $0, as: UTF8.self)) },
                    events: logs.map(parse))
    }
}
