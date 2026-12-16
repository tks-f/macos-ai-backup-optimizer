import Foundation

struct BackupDiagnostics {
    struct Status {
        let running: Bool
        let phase: String?
        let percent: Double?
        let changed: Date?

        fileprivate let mount: String?
        fileprivate let destination: String?
        var preparing: Bool { running && phase == "PreparingSourceVolumes" }

        init?(_ text: String) {
            guard let start = text.firstIndex(of: "{"),
                  let values = try? PropertyListSerialization.propertyList(
                    from: Data(text[start...].utf8), format: nil) as? [String: Any],
                  let flag = values["Running"] as? String, ["0", "1"].contains(flag) else { return nil }
            running = flag == "1"
            mount = values["DestinationMountPoint"] as? String
            destination = values["DestinationID"] as? String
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
    let cleanup: CleanupProgress?

    struct CleanupProgress {
        let total: Int
        let completed: Int
        let lastCompletion: Date?
        var remaining: Int { total - completed }
        var fraction: Double { Double(completed) / Double(total) }
    }

    // Only match the current preparation phase. A sync or a deletion attempt
    // is not a completion. Never retain paths or identifiers in the result.
    static func progress(_ data: Data, for status: Status) -> CleanupProgress? {
        guard status.preparing, let start = status.changed, let mount = status.mount,
              mount.hasPrefix("/Volumes/") else { return nil }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        var candidates = Set<String>()
        var completed = Set<String>()
        var process: Int?
        var last: Date?
        for line in data.split(separator: 10) {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let message = row["eventMessage"] as? String,
                  let stamp = row["timestamp"] as? String,
                  let date = clock.date(from: stamp), date >= start else { continue }
            if message.hasPrefix("Found incomplete backups ready for deletion") {
                // A new inventory supersedes the previous list. Reject truncated lists.
                candidates.removeAll()
                completed.removeAll()
                last = nil
                process = row["processID"] as? Int
                let list = message.trimmingCharacters(in: .whitespacesAndNewlines)
                guard list.hasSuffix(")"), !list.contains("<private>"), !list.contains("...") else { continue }
                candidates = interrupted(list)
            } else if let process, row["processID"] as? Int == process,
                      message.hasPrefix("Deleted incomplete backup '"), message.hasSuffix("'") {
                let path = String(message.dropFirst("Deleted incomplete backup '".count).dropLast())
                let name = (path as NSString).lastPathComponent
                guard path == mount + "/" + name, candidates.contains(name),
                      completed.insert(name).inserted else { continue }
                last = date
            }
        }
        guard process != nil, !candidates.isEmpty else { return nil }
        return CleanupProgress(total: candidates.count, completed: completed.count, lastCompletion: last)
    }

    private static func interrupted(_ message: String) -> Set<String> {
        Set(message.matches(of: #/\b\d{4}-\d{2}-\d{2}-\d{6}\.interrupted\b/#).map { String($0.output) })
    }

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
                finding = .cleanup(interrupted(message).count)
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

    private static func currentStatus() -> Status? {
        guard let data = try? Engine.run("/usr/bin/tmutil", ["status"], timeout: 10) else { return nil }
        return Status(String(decoding: data, as: UTF8.self))
    }

    static func read() -> Self {
        let initial = currentStatus()
        let predicate = #"process == "backupd" AND subsystem == "com.apple.TimeMachine" AND (category == "IOCheck" OR category == "Cancellation" OR eventMessage BEGINSWITH "Found incomplete backups ready for deletion" OR eventMessage BEGINSWITH "Deleted incomplete backup")"#
        let recent = Date().addingTimeInterval(-3 * 3600)
        let start = initial?.preparing == true ? min(initial?.changed ?? recent, recent) : recent
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let logs = try? Engine.run("/usr/bin/log", ["show", "--start", format.string(from: start), "--info",
                                                   "--style", "ndjson", "--predicate", predicate], timeout: 90)
        let status = currentStatus()
        var cleanup: CleanupProgress?
        if let status, status.preparing, initial?.preparing == true, initial?.changed == status.changed,
           initial?.destination == status.destination, initial?.mount == status.mount, let logs {
            cleanup = progress(logs, for: status)
        }
        return Self(status: status, events: logs.map(parse), cleanup: cleanup)
    }
}
