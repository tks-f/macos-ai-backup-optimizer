import Foundation

@main
struct AppTests {
    static func main() throws {
        precondition(DiskAccess.fromError(EPERM) == .denied)
        precondition(DiskAccess.fromError(EACCES) == .denied)
        precondition(DiskAccess.fromError(ENOENT) == .unknown)
        precondition(DiskAccess.isPermissionError("tmutil: addexclusion requires Full Disk Access privileges."))
        precondition(DiskAccess.isPermissionError("removeexclusion requires full disk access"))
        precondition(!DiskAccess.isPermissionError("User canceled."))
        do {
            _ = try Engine.run("/bin/sleep", ["1"], timeout: 0.1)
            fatalError("A stalled query must time out")
        } catch Failure.timedOut {}
        let root = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = root.appendingPathComponent(".claude/projects")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        let project = projects.path
        var consolidation = Snapshot(fixed: [project + "/example/test.jsonl"])
        consolidation.candidates = [project]
        consolidation.pending = [project]
        consolidation.states[project] = .present
        consolidation.warnings = [root.path + "/.claude/remote-settings.json"]
        consolidation.unsafe = [root.path + "/Library/Application Support/Claude/Cache"]
        precondition(consolidation.canRegister(project, home: root.path))
        let legacy = project + "/example/test.jsonl"
        let agent = project + "/example/session/subagents"
        let keep = [project + "/example/memory/note.jsonl", project + "/example/settings.json",
                    project + "-old/example/test.jsonl", project + "/other/subagents"]
        consolidation.fixed.formUnion(keep + [agent])
        consolidation.states[legacy] = .missing
        consolidation.states[agent] = .present
        let plan = ProjectConsolidation(snapshot: consolidation, home: root.path)!
        precondition(plan.children == [legacy, agent])
        let withParent = consolidation.fixed.union([project])
        try plan.verifyParent(fixed: withParent, excluded: [project], removed: [])
        try plan.verifyParent(fixed: Set(keep + [project]), excluded: [project], removed: plan.children)
        for (fixedPaths, effective) in [(consolidation.fixed, Set([project])), (withParent, Set<String>()),
                                        (withParent.subtracting(keep), Set([project]))] {
            do {
                try plan.verifyParent(fixed: fixedPaths, excluded: effective, removed: [])
                fatalError("Missing parent or unrelated changes must stop consolidation")
            } catch Failure.verification {}
        }
        try FileManager.default.createDirectory(atPath: agent, withIntermediateDirectories: true)
        var simulated = plan.original
        var operations = [Action]()
        try plan.perform(snapshot: consolidation, read: { simulated }, effective: { $0 }) { paths, action in
            operations.append(action)
            if action == .add { simulated.formUnion(paths) }
            else { simulated.subtract(paths) }
        }
        precondition(operations == [.add, .remove, .prune] && simulated == Set(keep + [project]))
        simulated = plan.original
        do {
            try plan.perform(snapshot: consolidation, read: { simulated }, effective: { _ in [] }) { paths, action in
                precondition(action == .add)
                simulated.formUnion(paths)
            }
            fatalError("No child removal without effective parent coverage")
        } catch Failure.verification {}
        precondition(simulated == withParent)
        // tmutil may replace an existing cache link with its real path on write.
        let link = root.path + "/Cache"
        let target = link + ".noindex"
        let fm = FileManager.default
        do {
            let cache = root.path + "/Library/Application Support/Claude/Cache"
            let real = cache + ".noindex"
            try fm.createDirectory(atPath: real, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: cache, withDestinationPath: "Cache.noindex")
            var review = Snapshot(states: [cache: .unsafe], candidates: [cache], unsafe: [cache])
            review.checkCacheLink(home: root.path) { $0 }
            precondition(review.hasNoWarnings && review.excludedLinks[cache] == real)
            precondition(!review.canRegister(cache) && review.unsafe.contains(cache))
            review.checkCacheLink(home: root.path) { _ in [] }
            precondition(review.needsReview == [cache])
            review.checkCacheLink(home: root.path) { _ in throw Failure.unavailable }
            precondition(!review.hasNoWarnings)
            review.checkCacheLink(home: root.path) { paths in
                try fm.moveItem(atPath: real, toPath: real + ".old")
                return paths
            }
            precondition(review.needsReview == [cache])
            try fm.moveItem(atPath: cache, toPath: cache + ".old")
            try fm.createSymbolicLink(atPath: cache, withDestinationPath: "Cache.noindex.old")
            review.checkCacheLink(home: root.path) { _ in fatalError("Unexpected target") }
            precondition(!review.hasNoWarnings)
            print("PASS: read-only cache guidance and unresolved links")
        }
        try fm.createDirectory(atPath: target, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: "Cache.noindex")
        var linked = consolidation
        linked.fixed.insert(link)
        linked.states[link] = .unsafe
        let linkedPlan = ProjectConsolidation(snapshot: linked, home: root.path)!
        simulated = linked.fixed
        try linkedPlan.perform(snapshot: linked, read: { simulated }, effective: { $0 }) { paths, action in
            precondition(!paths.contains(link) && !paths.contains(target))
            if action == .add {
                simulated.formUnion(paths)
                simulated.remove(link)
                simulated.insert(target)
            } else { simulated.subtract(paths) }
        }
        precondition(simulated == Set(keep + [project, target]))
        func rejectDrift(_ current: Set<String>) throws {
            do {
                try linkedPlan.verifyParent(fixed: current, excluded: [project], removed: [])
                fatalError("Unexpected fixed paths or a changed link must stop consolidation")
            } catch Failure.verification {}
        }
        let normalized = withParent.union([target])
        try rejectDrift(withParent)
        try rejectDrift(normalized.union([link]))
        try rejectDrift(normalized.subtracting([agent]).union([root.path + "/other"]))
        try fm.moveItem(atPath: target, toPath: target + ".old")
        try rejectDrift(normalized)
        try fm.createDirectory(atPath: target, withIntermediateDirectories: true)
        try rejectDrift(normalized)
        try fm.moveItem(atPath: link, toPath: link + ".old")
        try fm.createSymbolicLink(atPath: link, withDestinationPath: "Cache.noindex.old")
        try rejectDrift(withParent.union([target + ".old"]))
        try rejectDrift(withParent.union([link]))
        print("PASS: cache link normalization, broken links, replacement and retargeting")
        // Match the migration size, including a stale transcript and unrelated fixed entries.
        var large = consolidation
        for i in 1...283 {
            let path = i <= 203 ? project + "/example/record-\(i).jsonl"
                                : project + "/example/session-\(i)/subagents"
            if i <= 203 {
                try Data().write(to: URL(fileURLWithPath: path))
            } else {
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            }
            large.fixed.insert(path)
            large.states[path] = .present
        }
        let migration = ProjectConsolidation(snapshot: large, home: root.path)!
        precondition(migration.children.count == 285)
        var sizes = [Int]()
        simulated = large.fixed
        try migration.perform(snapshot: large, read: { simulated }, effective: { $0 }) { paths, action in
            sizes.append(paths.count)
            if action == .add { simulated.formUnion(paths) }
            else {
                precondition(simulated.contains(project))
                simulated.subtract(paths)
            }
        }
        precondition(sizes == [1, 100, 100, 84, 1])
        precondition(simulated == Set(keep + [project]))
        simulated = large.fixed
        sizes.removeAll()
        do {
            try migration.perform(snapshot: large, read: { simulated }, effective: { $0 }) { paths, action in
                sizes.append(paths.count)
                if action == .add { simulated.formUnion(paths) }
                else {
                    simulated.subtract(paths)
                    simulated.remove(project)
                }
            }
            fatalError("Stop immediately if the parent disappears during cleanup")
        } catch Failure.verification {}
        precondition(sizes == [1, 100])
        print("PASS: parent-first consolidation, 285 fixed entries, stop on drift")
        consolidation.states[agent] = .unsafe
        precondition(ProjectConsolidation(snapshot: consolidation, home: root.path) == nil)
        consolidation.warnings.insert(root.path + "/.claude")
        precondition(!consolidation.canRegister(project, home: root.path))
        consolidation.warnings = []
        consolidation.unsafe.insert(project + "/example")
        precondition(!consolidation.canRegister(project, home: root.path))
        consolidation.unsafe = [root.path + "/other"]
        consolidation.fixed = []
        precondition(consolidation.canRegister(project, home: root.path))
        consolidation.warnings = [root.path + "/.claude/remote-settings.json"]
        precondition(!consolidation.canRegister(project, home: root.path))
        let old = project + "/example/test.jsonl.superseded-1"
        let oldReport = Snapshot(full: true, fixed: [project, old], states: [project: .present, old: .missing], candidates: [project])
        let oldPlan = ProjectConsolidation(snapshot: oldReport, home: root.path)!
        precondition(oldPlan.children == [old])
        for invalid in [old + "/extra", project + "/example/.jsonl.superseded-1",
                        project + "/example/note.json.superseded-1", project + "/example/memory/note.jsonl.superseded-1"] {
            precondition(!ProjectConsolidation.isLegacy(invalid, parent: project))
        }
        simulated = oldReport.fixed
        try oldPlan.perform(snapshot: oldReport, read: { simulated }, effective: { $0 }) { paths, operation in
            precondition(operation == .prune && paths == [old])
            simulated.subtract(paths)
        }
        precondition(simulated == [project])
        print("PASS: legacy superseded transcript cleanup and isolated unsafe paths")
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
        let outside = root.path + "-other/gone"
        let auto = Snapshot(fixed: [missing, outside, present, alias.path],
                            states: [missing: .missing, outside: .missing, present: .present, alias.path: .unsafe])
        let scheduled = auto.cleanup(.automatic, owned: auto.fixed, home: root.path)
        var registrations = auto.fixed
        try commit(scheduled, action: .prune, snapshot: auto, read: { registrations }) { paths, adding in
            precondition(!adding && paths == [missing])
            registrations.subtract(paths)
        }
        precondition(registrations == [outside, present, alias.path])
        print("PASS: automatic cleanup only removes owned missing home registrations")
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
        // XPC carries paths as strings. They are never passed through a shell.
        let tricky = root.path + "/a 'quoted' $name; (test) 空白"
        func validate(_ command: String, _ paths: [String], _ fixed: Set<String>, covered: Bool = false) throws -> [String] {
            try HelperPolicy.arguments(command, paths: paths, home: root.path, fixed: fixed,
                                       covered: covered, parentExcluded: covered)
        }
        let args = try validate("prune", [tricky], [tricky])
        precondition(args == ["removeexclusion", "-p", tricky])
        let safe = try validate("addFull", [project], [])
        precondition(safe == ["addexclusion", "-p", project])
        let pruning = try validate("prune", [legacy], [project, legacy], covered: true)
        precondition(pruning == ["removeexclusion", "-p", legacy])
        for (verb, paths, covered) in [("prune", [present], false), ("remove", [agent], true),
                                       ("add", [alias.path], false), ("add", [root.path], false),
                                       ("add", ["/private/tmp"], false), ("exec", [tricky], false),
                                       ("prune", [tricky, tricky], false), ("prune", [], false),
                                       ("prune", (0...100).map { tricky + String($0) }, false)] {
            do {
                _ = try validate(verb, paths, verb == "add" ? [] : Set(paths), covered: covered)
                fatalError("Rejected helper input accepted")
            } catch Failure.changed {}
        }
        let repo = root.path + "/Example"
        try fm.createDirectory(atPath: repo + "/nested/.claude/worktrees", withIntermediateDirectories: true)
        let protectedFolder = root.path + "/.codex/memories"
        try fm.createDirectory(atPath: protectedFolder, withIntermediateDirectories: true)
        precondition(!ExclusionPolicy.safeTree(repo, deadline: .now() + 1))
        let normalFolder = try validate("folder", [other.path], [])
        precondition(normalFolder == ["addexclusion", "-p", other.path])
        for (op, path) in [("folder", repo), ("folder", protectedFolder), ("add", project),
                           ("addFull", protectedFolder), ("addFull", other.path), ("folder", project)] {
            do {
                _ = try validate(op, [path], [])
                fatalError("Policy accepted protected or unlisted data")
            } catch Failure.protectedTree {} catch Failure.changed {}
        }
        let firefox = root.path + "/Library/Caches/Firefox"
        let caches = root.path + "/Library/Caches"
        try fm.createDirectory(atPath: firefox, withIntermediateDirectories: true)
        precondition(ExclusionPolicy.outermost([firefox, caches, caches + "Other"]) == [caches, caches + "Other"])
        do {
            _ = try validate("folder", [caches, firefox], [])
            fatalError("Nested selection should have been normalized")
        } catch Failure.changed {}
        let requested = Set((0..<201).map { "entry-\($0)" })
        let partial = Set(requested.prefix(103))
        precondition(ChangeProgress(requested: requested, action: .add, fixed: partial).reflected == 103)
        precondition(ChangeProgress(requested: requested, action: .remove, fixed: partial).reflected == 98)
        print("PASS: shared protection, full-only paths, nested selections and partial results")
        let stalled = Process()
        stalled.executableURL = URL(fileURLWithPath: "/bin/sleep")
        stalled.arguments = ["10"]
        do {
            _ = try TimedCommand.run(stalled, deadline: .now() + 0.2)
            fatalError("Timed out helper command returned success")
        } catch Failure.timedOut { precondition(!stalled.isRunning) }
        let expired = Process()
        expired.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        do {
            _ = try TimedCommand.run(expired, deadline: .now())
            fatalError("Expired job started")
        } catch Failure.timedOut { precondition(expired.processIdentifier == 0) }
        let quick = Process()
        quick.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        let (code, _) = try TimedCommand.run(quick, deadline: .now() + 3)
        precondition(code == 0)
        print("PASS: helper deadline before launch, timeout and normal exit")
        precondition(!HelperClient.signed)
        print("PASS: fail closed on unsigned clients and invalid helper requests")
        print("PASS: cleanup policy, symlinks, stale selection and verification")
        do {
            let a = root.path + "/Build Cache"
            let b = a + "/Child"
            let other = root.path + "/External"
            try fm.createDirectory(atPath: b, withIntermediateDirectories: true)
            try Data(repeating: 65, count: 65536).write(to: URL(fileURLWithPath: b + "/sample"))
            let bytes = try Engine.bytes([a])
            let nested = try Engine.bytes([a,b])
            precondition(bytes > 0 && nested == bytes)
            var capacity = Capacity(values: [a: bytes, b: 1024])
            precondition(capacity.total([a,b]) == bytes && capacity.total([a,other]) == nil)
            capacity.values[other] = Int64.max
            precondition(capacity.total([a,other]) == nil)
            var s = Snapshot(states: [a: .present,b: .present], folders: [a,b,other],
                suggestions: [a:.build,b:.cache,other:.downloads])
            precondition(s.recommended(in: s.folders, folders: true) == [a])
            precondition(s.recommended(in: [b], folders: true) == [b])
            s.blockedFolders = [b]
            precondition(s.recommended(in: [b], folders: true).isEmpty)
            precondition(s.recommendation(other) == .caution && s.recommendation(project) == .caution)
            s.suggestions[other] = .cloud
            precondition(s.recommendation(other) == .optional)
            s.candidates = [a, project]; s.pending = s.candidates
            precondition(s.recommended(in: s.candidates, folders: false) == [a])
            s.unsafe = [b]
            precondition(s.recommended(in: s.candidates, folders: false).isEmpty)
            print("PASS: recommended selection, cloud risk, actual du and nested totals")

            let add = ChangeRecord(kind: .folder, before: [], after: [a], owned: [],
                adding: [a], removing: [], success: true)
            var history = ChangeHistory()
            history.append(add)
            let suite = "SiftTests." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            history.save(to: defaults)
            history = ChangeHistory.load(from: defaults)
            precondition(history.latest?.id == add.id)
            s = Snapshot(fixed: [a], states: [a:.present])
            let inverse = try add.inverse(in: s, home: root.path)
            precondition(inverse.count == 1 && inverse[0].0 == .remove && inverse[0].1 == [a])
            var actual: Set<String> = [a]
            try commit(inverse[0].1, action: inverse[0].0, snapshot: s, expected: [a], read: { actual }) {
                batch, adding in precondition(!adding); actual.subtract(batch)
            }
            precondition(actual.isEmpty)
            do {
                try commit([a], action: .remove, snapshot: s, expected: [a], read: { [a,other] }) {
                    _,_ in fatalError("Changed list must stop undo")
                }
                fatalError("Drift accepted")
            } catch Failure.changed {}
            precondition(!add.matches([a,other]))
            history.append(ChangeRecord(kind: .undo, before: [a], after: [], owned: [],
                adding: [], removing: [a], success: true, reverses: add.id))
            precondition(history.latest == nil)
            let remove = ChangeRecord(kind: .remove, before: [a], after: [], owned: [a],
                adding: [], removing: [a], success: true, identities: ChangeRecord.capture([a]))
            s = Snapshot(states: [a:.present], folders: [a])
            let restored = try remove.inverse(in: s, home: root.path)
            precondition(restored[0].0 == .folder && remove.previouslyOwned == [a])
            try commit(restored[0].1, action: restored[0].0, snapshot: s, expected: [], read: { actual }) {
                batch, adding in precondition(adding); actual.formUnion(batch)
            }
            precondition(actual == [a])
            s.protected = [b]
            do { _ = try remove.inverse(in: s, home: root.path); fatalError("Protected destination") }
            catch Failure.protectedTree {}
            s.protected = []
            try fm.moveItem(atPath: a, toPath: other)
            try fm.createDirectory(atPath: a, withIntermediateDirectories: false)
            do { _ = try remove.inverse(in: s, home: root.path); fatalError("Replaced folder") }
            catch Failure.changed {}
            let partial = ChangeRecord(kind: .add, before: [], after: [a], owned: [],
                adding: [a,b], removing: [], success: false)
            precondition(!partial.matches([a]) && partial.paths == [a])
            for _ in 0..<55 { history.append(partial) }
            precondition(history.entries.count == 50)
            print("PASS: history persistence, inverse changes, replacement, protection, partial results and drift")
        }
        let running = BackupDiagnostics.Status("""
        Backup session status:
        { BackupPhase = PreparingSourceVolumes; Running = 1; Percent = "-1"; DateOfStateChange = "2026-12-16 07:46:25 +0000"; }
        """)
        precondition(running?.running == true && running?.percent == nil && running?.changed != nil)
        precondition(BackupDiagnostics.Status("{ Running = 0; }")?.running == false)
        precondition(BackupDiagnostics.Status("{ Running = 1; Percent = \"0.25\"; }")?.percent == 25)
        precondition(BackupDiagnostics.Status("unavailable") == nil)
        let samples = [
            "Found incomplete backups ready for deletion: 2026-12-12-101010.interrupted 2026-12-13-101010.interrupted",
            "Wrote 1 50 MB file at 52.33 MB/s to example",
            "Concurrently wrote 500 4 KB files at 1.76 MB/s to example",
            "Failed destination write test with error Code=60 Operation timed out",
            "Backupd exiting because cancellation took too long"
        ]
        var lines = Data()
        for message in samples {
            lines.append(try JSONSerialization.data(withJSONObject: ["timestamp":"2026-12-16 16:46:38.743267+0900", "category":"IOCheck", "eventMessage":message]))
            lines.append(10)
        }
        let events = BackupDiagnostics.parse(lines)
        precondition(events.map(\.finding) == [.cancelled,.timeout,.smallRate("1.76 MB/s"),.writeRate("52.33 MB/s"),.cleanup(2)])
        print("PASS: read-only diagnostic status and event parsing")
        let session = BackupDiagnostics.Status("""
        { Running = 1; BackupPhase = PreparingSourceVolumes; DestinationMountPoint = "/Volumes/Test";
          DateOfStateChange = "2026-12-16 07:46:25 +0000"; }
        """)!
        let first = "2026-12-12-101010.interrupted"
        let second = "2026-12-13-101010.interrupted"
        let prefix = "Found incomplete backups ready for deletion: "
        let inventory = prefix + "(\n  (\(first)), (\(first)), (\(second)), (2026-12-10-012345.previous)\n)"
        let deletion = "Deleted incomplete backup '/Volumes/Test/"
        func record(_ message: String, _ time: String = "16:46:56", pid: Int = 1) throws -> Data {
            var data = try JSONSerialization.data(withJSONObject: [
                "eventMessage": message, "processID": pid, "timestamp": "2026-12-16 \(time).123456+0900"
            ])
            data.append(10)
            return data
        }
        func summary(_ data: Data) -> BackupDiagnostics.CleanupProgress? {
            BackupDiagnostics.progress(data, for: session)
        }
        let one = deletion + first + "'"
        let two = deletion + second + "'"
        var logData = try record(inventory, "16:45:00") + record(one)
        precondition(summary(logData) == nil)
        logData += try record(inventory)
        logData += try record("Deleted incomplete backup '/Volumes/Other/" + first + "'")
        logData += try record(one, pid: 2)
        logData += try record(deletion + "2026-11-30-141401.interrupted'")
        logData += try record("FULLFSYNC succeeded for '/Volumes/Test/" + first + "'")
        precondition(summary(logData)?.completed == 0 && summary(logData)?.total == 2)
        logData += try record(one, "20:01:00")
        let partialCleanup = summary(logData)!
        precondition(partialCleanup.fraction == 0.5 && partialCleanup.remaining == 1 && partialCleanup.lastCompletion != nil)
        logData += try record(one, "20:02:00")
        precondition(summary(logData)?.lastCompletion == partialCleanup.lastCompletion)
        logData += try record(two, "20:03:00")
        precondition(summary(logData)?.fraction == 1 && summary(logData)?.remaining == 0)
        precondition(BackupDiagnostics.progress(logData, for: BackupDiagnostics.Status("{ Running = 0; }")!) == nil)
        let truncated = try record(prefix + "(" + first, "20:04:00")
        let redacted = try record(prefix + "(<private>)", "20:04:00")
        precondition(summary(logData + truncated) == nil && summary(logData + redacted) == nil)
        print("PASS: current cleanup scope, unique completions, missing evidence and long preparation")
        if CommandLine.arguments.contains("--diagnose") {
            let result = BackupDiagnostics.read()
            print("Cleanup", result.cleanup as Any)
            print("Diagnostic status", result.status?.phase ?? "unknown", result.status?.changed as Any)
            for event in result.events ?? [] { print(event.time, event.finding) }
        }
        if CommandLine.arguments.contains("--preview") {
            let report = try Engine.scan(script: "timemachine-exclusions.sh", full: false)
            print("Fixed", report.fixed.count, "missing fixed", report.stale.count,
                  "candidates", report.candidates.count, "protected", report.protected.count,
                  "warnings", report.warnings.count, "unsafe", report.unsafe.count, "review", report.needsReview.count, "verified links", report.excludedLinks.count)
        }
    }
}
