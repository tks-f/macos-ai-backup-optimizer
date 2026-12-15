import Foundation
import Darwin

enum PathState { case present, missing, unsafe }
enum Suggestion { case build, package, cache, cloud, iCloud, downloads, logs }
enum Cleanup: String, CaseIterable {
    case confirm, automatic

    init(saved: String?) {
        self = saved.flatMap(Self.init(rawValue:)) ?? .confirm
    }
}
enum Action { case add, folder, remove, prune }
enum Failure: Error { case changed, unavailable, timedOut, authorization(String), verification, command(String, Int32), invalid(Int) }

func inspect(_ path: String) -> PathState {
    guard path.hasPrefix("/"), !path.hasPrefix("/Volumes/"),
          !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return .unsafe }
    let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
    guard !parts.contains(where: { $0.isEmpty || $0 == ".." || $0 == "." }) else { return .unsafe }
    var current = ""
    for part in parts {
        current += "/" + part
        var info = stat()
        if lstat(current, &info) != 0 {
            return errno == ENOENT ? .missing : .unsafe
        }
        if info.st_mode & S_IFMT == S_IFLNK { return .unsafe }
    }
    return .present
}

struct Snapshot {
    var fixed: Set<String> = []
    var states: [String: PathState] = [:]
    var candidates: Set<String> = []
    var folders: Set<String> = []
    var suggestions: [String: Suggestion] = [:]
    var blockedFolders: Set<String> = []
    func groupName(_ path: String) -> String {
        if suggestions[path] == .iCloud { return "iCloud Drive" }
        return Engine.toolName(path, home: Engine.home)
    }

    var availableFolders: Set<String> {
        folders.subtracting(blockedFolders).subtracting(excluded).subtracting(fixed)
    }
    var protected: Set<String> = []
    var excluded: Set<String> = []
    var warnings: Set<String> = []
    var unsafe: Set<String> = []
    var pending: Set<String> = []
    var stale: Set<String> { fixed.filter { states[$0] == .missing } }
    var canAdd: Bool { warnings.isEmpty && unsafe.isEmpty }

    func cleanup(_ mode: Cleanup, owned: Set<String>, home: String) -> Set<String> {
        guard mode == .automatic else { return [] }
        return stale.intersection(owned).filter { $0.hasPrefix(home + "/") }
    }
}

func commit(_ selected: Set<String>, action: Action, snapshot: Snapshot,
            read: () throws -> Set<String>, change: ([String], Bool) throws -> Void) throws {
    guard !selected.isEmpty else { throw Failure.changed }
    let before = try read()
    let adding = action == .add || action == .folder
    switch action {
    case .folder:
        guard selected.isSubset(of: snapshot.availableFolders), selected.isDisjoint(with: before),
              selected.allSatisfy({ Engine.isDirectory($0) }) else { throw Failure.changed }
    case .add:
        guard snapshot.canAdd, selected.isSubset(of: snapshot.pending),
              selected.isDisjoint(with: before) else { throw Failure.changed }
    case .remove, .prune:
        guard selected.isSubset(of: before.intersection(snapshot.fixed)) else { throw Failure.changed }
    }
    let required: PathState = action == .prune ? .missing : .present
    guard selected.allSatisfy({ snapshot.states[$0] == required && inspect($0) == required })
    else { throw Failure.changed }
    try change(selected.sorted(), adding)
    // Preferences can lag behind tmutil. Retry only the read.
    for delay in [0.0, 0.2, 0.5, 1.0] {
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        let after = try read()
        if adding ? selected.isSubset(of: after) : selected.isDisjoint(with: after) { return }
    }
    throw Failure.verification
}

enum Engine {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    static func run(_ binary: String, _ args: [String], inventory: Bool = false,
                    timeout: TimeInterval? = nil) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        var env = ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        if inventory { env["OPTIMIZER_INVENTORY"] = "1" }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        let authorizing = binary == "/usr/bin/osascript"
        if authorizing { process.standardError = pipe }
        else { process.standardError = FileHandle.nullDevice }
        try process.run()
        let deadline = timeout.map { DispatchTime.now() + $0 }
        let timer = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        if let deadline { DispatchQueue.global().asyncAfter(deadline: deadline, execute: timer) }
        defer { timer.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if let deadline, DispatchTime.now() >= deadline, process.terminationReason == .uncaughtSignal {
            throw Failure.timedOut
        }
        if process.terminationStatus != 0 {
            if authorizing {
                let detail = String(decoding: data.prefix(1200), as: UTF8.self)
                throw Failure.authorization(detail.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            throw Failure.command(binary, process.terminationStatus)
        }
        return data
    }

    static func fixed() throws -> Set<String> {
        let data = try run("/usr/bin/defaults", ["export", "/Library/Preferences/com.apple.TimeMachine", "-"])
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dict = plist as? [String: Any], !dict.isEmpty else { throw Failure.invalid(#line) }
        if dict["SkipPaths"] == nil { return [] }
        guard let paths = dict["SkipPaths"] as? [String] else { throw Failure.invalid(#line) }
        return Set(paths)
    }

    static func excluded(_ paths: Set<String>) throws -> Set<String> {
        let ordered = paths.sorted()
        var found = Set<String>()
        for start in stride(from: 0, to: ordered.count, by: 100) {
            try Task.checkCancellation()
            let batch = Array(ordered.dropFirst(start).prefix(100))
            let data = try run("/usr/bin/tmutil", ["isexcluded"] + batch, timeout: batch.count == 1 ? 5 : 30)
            guard let output = String(data: data, encoding: .utf8) else { throw Failure.invalid(#line) }
            let lines = output.split(separator: "\n")
            guard lines.count == batch.count else { throw Failure.invalid(#line) }
            for (line, path) in zip(lines, batch) {
                let fields = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
                guard fields.count == 2,
                      fields[1].drop(while: { $0 == " " || $0 == "\t" }) == path
                else { throw Failure.invalid(#line) }
                switch fields[0] {
                case "[Excluded]": found.insert(path)
                case "[Included]": break
                default: throw Failure.invalid(#line)
                }
            }
        }
        return found
    }

    static func isDirectory(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }

    static func cloudFolders(home: String) -> Set<String> {
        let root = home + "/Library/CloudStorage"
        guard inspect(root) == .present,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [] }
        return Set(names.filter { !$0.hasPrefix(".") }.map { root + "/" + $0 }
            .filter { inspect($0) == .present && isDirectory($0) })
    }

    static func isICloudItem(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
        return values?.isUbiquitousItem == true
    }

    // Only dedicated cache locations are eligible. Keep profiles and application
    // support directories themselves out of the suggestion list.
    static let appCaches: [String: String] = {
        let caches = [
            "Google/Chrome": "Google Chrome", "Firefox": "Firefox",
            "com.apple.Safari": "Safari", "Microsoft Edge": "Microsoft Edge",
            "BraveSoftware/Brave-Browser": "Brave", "company.thebrowser.Browser": "Arc",
            "com.spotify.client": "Spotify", "com.apple.Music": "Apple Music",
            "com.apple.TV": "Apple TV", "us.zoom.xos": "Zoom",
            "com.microsoft.teams2": "Microsoft Teams", "com.tinyspeck.slackmacgap": "Slack"
        ]
        var entries = Dictionary(uniqueKeysWithValues: caches.map { ("Library/Caches/" + $0.key, $0.value) })
        let apps = [
            "Slack": "Slack", "discord": "Discord", "Notion": "Notion",
            "Canva": "Canva", "obsidian": "Obsidian", "Figma": "Figma",
            "Microsoft Teams": "Microsoft Teams", "Signal": "Signal", "WhatsApp": "WhatsApp"
        ]
        for (directory, name) in apps {
            for cache in ["Cache", "Code Cache", "GPUCache"] {
                entries["Library/Application Support/" + directory + "/" + cache] = name
            }
        }
        return entries
    }()

    static func toolName(_ path: String, home: String) -> String {
        let relative = String(path.dropFirst(home.count + 1))
        if path.hasPrefix(home + "/") {
            if let name = appCaches[relative] { return name }
            switch relative {
            case "Library/Mobile Documents/com~apple~CloudDocs": return "iCloud Drive"
            case "Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches": return "Xcode"
            case "Library/Application Support/Code/CachedData": return "Visual Studio Code"
            case ".gradle/caches": return "Gradle"
            case ".cache/go-build", "go/pkg/mod/cache/download": return "Go"
            case ".npm/_cacache": return "npm"
            case ".cache/pip": return "pip"
            case ".cache/uv": return "uv"
            case ".cargo/registry/cache": return "Cargo"
            default: break
            }
            if relative.hasPrefix("Library/CloudStorage/") {
                let account = relative.dropFirst("Library/CloudStorage/".count)
                for name in ["GoogleDrive", "OneDrive", "Dropbox", "Box", "SynologyDrive"] where account.hasPrefix(name) {
                    if name == "GoogleDrive" { return "Google Drive" }
                    if name == "SynologyDrive" { return "Synology Drive" }
                    return name
                }
                return "Cloud"
            }
        }
        let lower = path.lowercased()
        for name in ["Antigravity", "Claude", "Codex", "Cursor", "Gemini", "Grok", "pnpm"] {
            if lower.contains("/." + name.lowercased() + "/") ||
                lower.contains("/" + name.lowercased() + "/") ||
                lower.hasSuffix("/." + name.lowercased()) { return name }
        }
        return "macOS"
    }

    static func suggestions(home: String, isCloud: (String) -> Bool = isICloudItem) -> [String: Suggestion] {
        var result = Dictionary(uniqueKeysWithValues: cloudFolders(home: home).map { ($0, Suggestion.cloud) })
        for name in ["Library/Mobile Documents/com~apple~CloudDocs", "Desktop", "Documents"] {
            let path = home + "/" + name
            if inspect(path) == .present && isDirectory(path) && isCloud(path) {
                result[path] = .iCloud
            }
        }
        let rules: [(Suggestion, [String])] = [
            (.downloads, ["Downloads"]),
            (.build, ["Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches",
                      ".gradle/caches", ".cache/go-build"]),
            (.package, [".npm/_cacache", ".cache/pip", ".cache/uv", ".cargo/registry/cache",
                        "go/pkg/mod/cache/download", "Library/pnpm/store"]),
            (.cache, ["Library/Caches", "Library/Application Support/Code/CachedData"] + appCaches.keys),
            (.logs, ["Library/Logs"])
        ]
        for (reason, entries) in rules {
            for entry in entries {
                let path = home + "/" + entry
                if inspect(path) == .present && isDirectory(path) { result[path] = reason }
            }
        }
        return result
    }

    static func allowedFolder(_ path: String, home: String, protected: Set<String>) -> Bool {
        guard path.hasPrefix(home + "/"), inspect(path) == .present, isDirectory(path) else { return false }
        let lower = path.lowercased()
        let relative = "/" + lower.dropFirst(home.count + 1) + "/"
        let reserved = ["/.claude/", "/.codex/", "/.cursor/", "/.gemini/", "/.grok/",
                        "/.agents/", "/.git/", "/worktrees/", "/.worktrees/"]
        guard !reserved.contains(where: { relative.contains($0) }),
              relative != "/library/cloudstorage/", relative != "/library/mobile documents/",
              relative != "/library/",
              relative != "/library/application support/" else { return false }
        return !protected.contains { item in
            let key = item.lowercased()
            return lower == key || lower.hasPrefix(key + "/") || key.hasPrefix(lower + "/")
        }
    }

    static func scan(script: String, full: Bool, custom: Set<String> = []) throws -> Snapshot {
        var result = Snapshot(fixed: try fixed())
        let args = [script, "preview"] + (full ? ["--full"] : [])
        let data = try run("/bin/bash", args, inventory: true)
        guard let raw = String(data: data, encoding: .utf8), raw.last == "\0" else { throw Failure.invalid(#line) }
        let fields = raw.split(separator: "\0")
        guard !fields.isEmpty, fields.count.isMultiple(of: 2) else { throw Failure.invalid(#line) }
        var roots = Set<String>()
        for i in stride(from: 0, to: fields.count, by: 2) {
            let path = String(fields[i + 1])
            switch fields[i] {
            case "candidate": result.candidates.insert(path)
            case "protected": result.protected.insert(path)
            case "root": roots.insert(path)
            default: throw Failure.invalid(#line)
            }
        }
        guard !roots.isEmpty, !result.protected.isEmpty, !result.candidates.isEmpty else { throw Failure.invalid(#line) }
        let reserved = Set(result.protected.map { $0.lowercased() })
        var ancestors = Set<String>()
        for path in result.protected.union(roots) {
            var url = URL(fileURLWithPath: path).deletingLastPathComponent()
            while url.path != "/" {
                if !ancestors.insert(url.path.lowercased()).inserted { break }
                url.deleteLastPathComponent()
            }
        }
        result.protected.formUnion(roots)
        result.suggestions = suggestions(home: home)
        result.folders = Set(result.suggestions.keys).union(custom)
        result.blockedFolders = result.folders.filter {
            !allowedFolder($0, home: home, protected: result.protected)
        }
        for path in result.fixed.union(result.candidates).union(result.protected).union(result.folders) {
            result.states[path] = inspect(path)
        }
        result.protected = result.protected.filter { result.states[$0] != .missing }
        for path in result.candidates where result.states[path] != .missing {
            var parent = path.lowercased()
            if result.states[path] == .unsafe || ancestors.contains(parent) || roots.contains(path) {
                result.unsafe.insert(path)
            }
            while parent != "/" && !parent.isEmpty {
                if reserved.contains(parent) { result.unsafe.insert(path); break }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        let check = result.protected.union(result.candidates).filter { result.states[$0] == .present }
        result.excluded = try excluded(check)
        // A provider or app container can deny access independently of other folders.
        for folder in result.folders.subtracting(result.blockedFolders).subtracting(check) {
            do { result.excluded.formUnion(try excluded([folder])) }
            catch { result.blockedFolders.insert(folder) }
        }
        result.warnings = result.protected.filter { result.states[$0] == .unsafe || result.excluded.contains($0) }
        result.pending = result.candidates.intersection(check).subtracting(result.unsafe)
            .subtracting(result.excluded).subtracting(result.fixed)
        return result
    }
}
