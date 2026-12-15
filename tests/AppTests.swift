import Foundation

@main
struct AppTests {
    static func main() throws {
        do {
            _ = try Engine.run("/bin/sleep", ["1"], timeout: 0.1)
            fatalError("A stalled query must time out")
        } catch Failure.timedOut {}
        let root = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = root.appendingPathComponent("old cache").path
        let present = root.appendingPathComponent("new cache").path
        try Data().write(to: URL(fileURLWithPath: present))
        let alias = root.appendingPathComponent("alias")
        let cloud = root.appendingPathComponent("Library/CloudStorage/GoogleDrive-example")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let folders = Engine.cloudFolders(home: root.path)
        precondition(folders == [cloud.path])
        let cache = root.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let suggestions = Engine.suggestions(home: root.path)
        precondition(suggestions[cloud.path] == .cloud)
        precondition(suggestions[cache.path] == .build)
        precondition(suggestions.count == 2)
        let apps = [
            "Library/Caches/Google/Chrome": "Google Chrome",
            "Library/Caches/com.apple.Safari": "Safari",
            "Library/Application Support/Slack/Code Cache": "Slack",
            "Library/Application Support/discord/GPUCache": "Discord",
            "Library/Application Support/Notion/Cache": "Notion",
            "Library/Caches/us.zoom.xos": "Zoom"
        ]
        for name in Array(apps.keys) + ["Library/Application Support/Slack/Local Storage"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let detected = Engine.suggestions(home: root.path)
        for (relative, app) in apps {
            let path = root.path + "/" + relative
            precondition(detected[path] == .cache)
            precondition(Engine.toolName(path, home: root.path) == app)
        }
        precondition(detected[root.path + "/Library/Application Support/Slack/Local Storage"] == nil)
        precondition(Engine.toolName(cloud.path, home: root.path) == "Google Drive")
        for name in ["Desktop", "Documents", "Downloads", "Library/Mobile Documents/com~apple~CloudDocs"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let local = Engine.suggestions(home: root.path, isCloud: { _ in false })
        precondition(local[root.path + "/Desktop"] == nil)
        precondition(local[root.path + "/Documents"] == nil)
        precondition(local[root.path + "/Downloads"] == .downloads)
        let synced = Engine.suggestions(home: root.path, isCloud: { _ in true })
        precondition(synced[root.path + "/Desktop"] == .iCloud)
        precondition(synced[root.path + "/Documents"] == .iCloud)
        precondition(synced[root.path + "/Library/Mobile Documents/com~apple~CloudDocs"] == .iCloud)
        precondition(synced[root.path + "/Library/Mobile Documents"] == nil)
        precondition(Engine.allowedFolder(cloud.path, home: root.path, protected: []))
        precondition(!Engine.allowedFolder(root.path, home: root.path, protected: []))
        precondition(!Engine.allowedFolder(cloud.path, home: root.path, protected: [cloud.path + "/settings"]))
        precondition(!Engine.allowedFolder(cloud.path, home: root.path, protected: [root.path + "/Library"]))
        precondition(!Engine.allowedFolder(root.path + "/.codex/worktrees", home: root.path, protected: []))
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        precondition(inspect(missing) == .missing)
        precondition(inspect(present) == .present)
        precondition(inspect(alias.path + "/gone") == .unsafe)
        precondition(inspect("/Volumes/Offline/example") == .unsafe)
        precondition(inspect(root.path + "/../other") == .unsafe)
        var fixed: Set<String> = [missing, present]
        let scan = Snapshot(fixed: fixed, states: [missing: .missing, present: .present])
        precondition(Cleanup.allCases == [.confirm, .automatic])
        precondition(Cleanup(saved: "detect") == .confirm)
        precondition(Cleanup(saved: nil) == .confirm)
        precondition(Cleanup(saved: "automatic") == .automatic)
        precondition(scan.cleanup(.confirm, owned: [missing], home: root.path).isEmpty)
        precondition(scan.cleanup(.automatic, owned: [], home: root.path).isEmpty)
        precondition(scan.cleanup(.automatic, owned: fixed, home: root.path) == [missing])
        let read = { fixed }
        let remove: ([String], Bool) throws -> Void = { paths, adding in
            precondition(!adding)
            fixed.subtract(paths)
        }
        func attempt(_ paths: Set<String>, change: ([String], Bool) throws -> Void) throws {
            try commit(paths, action: .prune, snapshot: scan, read: read, change: change)
        }
        do { try attempt([present], change: remove); fatalError() } catch {}
        do { try attempt([missing], change: { _,_ in }); fatalError() } catch {}
        try Data().write(to: URL(fileURLWithPath: missing))
        do { try attempt([missing], change: remove); fatalError() } catch {}
        try FileManager.default.removeItem(atPath: missing)
        try attempt([missing], change: remove)
        precondition(fixed == [present])
        var reads = 0
        var writes = 0
        try commit([present], action: .remove, snapshot: scan, read: {
            reads += 1
            return reads <= 2 ? [present] : []
        }, change: { _, adding in
            precondition(!adding)
            writes += 1
        })
        precondition(writes == 1 && reads == 3)
        var ready = Snapshot(states: [present: .present], pending: [present])
        fixed = []
        let add: ([String], Bool) throws -> Void = { paths, adding in
            precondition(adding)
            fixed.formUnion(paths)
        }
        ready.warnings = [missing]
        do {
            try commit([present], action: .add, snapshot: ready, read: read, change: add)
            fatalError("Protection warnings must block additions")
        } catch {}
        precondition(fixed.isEmpty)
        ready.warnings = []
        try commit([present], action: .add, snapshot: ready, read: read, change: add)
        precondition(fixed == [present])
        let other = root.appendingPathComponent("Local Folder")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let selected: Set<String> = [cloud.path, other.path]
        var folderReport = Snapshot(states: [cloud.path: .present, other.path: .present], folders: selected)
        folderReport.excluded = [cloud.path]
        precondition(folderReport.availableFolders == [other.path])
        do {
            try commit(selected, action: .folder, snapshot: folderReport, read: read, change: add)
            fatalError("Already excluded cloud folders must be skipped")
        } catch {}
        folderReport.excluded = []
        try commit(selected, action: .folder, snapshot: folderReport, read: read, change: add)
        precondition(fixed == selected.union([present]))
        // Exercise quoting and the second path check without privileges or tmutil.
        let mockScript = Engine.changeScript.replacingOccurrences(of: "/usr/bin/tmutil", with: "/bin/echo")
        let mockAuth = Engine.authorizationScript.replacingOccurrences(of: " with administrator privileges", with: "")
        precondition(!mockScript.contains("tmutil") && !mockAuth.contains("administrator privileges"))
        let tricky = root.path + "/a 'quoted' $name; (test) 空白"
        let arguments = ["-e", mockAuth, "--", mockScript, "optimizer", "removeexclusion", "missing"]
        let output = try Engine.run("/usr/bin/osascript", arguments + [tricky])
        precondition(String(decoding: output, as: UTF8.self) == "removeexclusion -p " + tricky + "\n")
        do {
            _ = try Engine.run("/usr/bin/osascript", arguments + [present])
            fatalError("A recreated path must stop cleanup")
        } catch {}
        print("PASS: cleanup policy, symlinks, stale selection and verification")
        if CommandLine.arguments.contains("--preview") {
            let report = try Engine.scan(script: "timemachine-exclusions.sh", full: false)
            print("Fixed", report.fixed.count, "missing fixed", report.stale.count,
                  "candidates", report.candidates.count, "protected", report.protected.count,
                  "warnings", report.warnings.count, "unsafe", report.unsafe.count)
        }
    }
}
