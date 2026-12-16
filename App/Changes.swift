import Foundation
import CryptoKit

struct ChangeProgress {
    let reflected: Int
    init(requested: Set<String>, action: Action, fixed: Set<String>) {
        let present = requested.intersection(fixed).count
        reflected = action == .add || action == .folder ? present : requested.count - present
    }
}

extension Engine {
    static func apply(_ paths: Set<String>, action: Action, snapshot: Snapshot, covered: Bool = false, expected: Set<String>? = nil) throws {
        let adding = action == .add || action == .folder
        let protected = snapshot.protected.subtracting(snapshot.warnings)
        if adding {
            if action == .folder {
                let deadline = DispatchTime.now() + 30
                guard paths.allSatisfy({ allowedFolder($0, home: home, protected: snapshot.protected)
                    && ExclusionPolicy.safeTree($0, deadline: deadline) }) else { throw Failure.protectedTree }
            } else {
                guard paths.allSatisfy({ ExclusionPolicy.tool($0, home: home, full: snapshot.full) }) else { throw Failure.changed }
            }
            guard try excluded(protected.union(paths)).isEmpty else { throw Failure.changed }
        }
        try commit(paths, action: action, snapshot: snapshot, expected: expected, read: fixed) { selected, _ in
            try HelperClient.update(action, paths: selected, covered: covered, full: snapshot.full)
        }
        if adding {
            guard try excluded(paths) == paths, try excluded(protected).isEmpty
            else { throw Failure.verification }
        }
    }

    static func bytes(_ paths: Set<String>) throws -> Int64 {
        var total: Int64 = 0
        let roots = paths.filter { path in
            !paths.contains(where: { path.hasPrefix($0 + "/") })
        }.sorted()
        for start in stride(from: 0, to: roots.count, by: 40) {
            let group = Array(roots.dropFirst(start).prefix(40))
            let output = try run("/usr/bin/du", ["-skx"] + group, timeout: 30)
            let rows = String(decoding: output, as: UTF8.self).split(separator: "\n")
            guard rows.count == group.count else { throw Failure.unavailable }
            for row in rows {
                guard let value = Int64(row.prefix(while: { $0.isNumber })) else { throw Failure.unavailable }
                total += value * 1024
            }
        }
        return total
    }
}

extension ProjectConsolidation {
    // Re-read both the explicit registration and effective status between operations.
    func perform(snapshot: Snapshot,
                 read: () throws -> Set<String> = Engine.fixed,
                 effective: (Set<String>) throws -> Set<String> = Engine.excluded,
                 change: (Set<String>, Action) throws -> Void) throws {
        guard snapshot.fixed == original, try read() == original else { throw Failure.changed }
        if !original.contains(parent) {
            try change([parent], .add)
        }
        var removed = Set<String>()
        func verify() throws {
            try verifyParent(fixed: read(), excluded: effective([parent]), removed: removed)
        }
        try verify()
        for action in [Action.remove, .prune] {
            let state: PathState = action == .remove ? .present : .missing
            let ordered = children.filter { snapshot.states[$0] == state }.sorted()
            for index in stride(from: 0, to: ordered.count, by: 100) {
                let batch = Set(ordered.dropFirst(index).prefix(100))
                try verify()
                guard batch.allSatisfy({ inspect($0) == state }) else { throw Failure.changed }
                try change(batch, action)
                removed.formUnion(batch)
                try verify()
            }
        }
        let present = children.filter { inspect($0) == .present }
        guard removed == children, try effective(present) == present else { throw Failure.verification }
    }
}

enum Recommendation {
    case recommended, optional, caution
}

extension Snapshot {
    func recommendation(_ path: String) -> Recommendation {
        switch suggestions[path] {
        case .build, .cache, .package: return .recommended
        case .logs, .cloud, .iCloud: return .optional
        case .downloads: return .caution
        case nil:
            guard candidates.contains(path) else { return .caution }
            switch (path as NSString).lastPathComponent {
            case "Cache", "cache", "Code Cache", "GPUCache", "CacheStorage", "ScriptCache",
                 "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "ShaderCache",
                 "GrShaderCache", "CachedData": return .recommended
            case "logs", "log", "Crashpad", "debug", "BrowserMetrics": return .optional
            default: return .caution
            }
        }
    }

    func recommended(in visible: Set<String>, folders: Bool) -> Set<String> {
        let eligible = folders ? availableFolders : pending.intersection(candidates)
        return ExclusionPolicy.outermost(visible.intersection(eligible).filter {
            recommendation($0) == .recommended && (folders || canRegister($0))
        })
    }
}

struct Capacity {
    var values: [String: Int64] = [:]
    var failed = Set<String>()

    func total(_ paths: Set<String>) -> Int64? {
        var sum: Int64 = 0
        for path in ExclusionPolicy.outermost(paths) {
            guard let value = values[path], value >= 0, value <= Int64.max - sum else { return nil }
            sum += value
        }
        return sum
    }
}


// The history holds only affected paths. Compare a digest of all fixed entries
// before undo, so unrelated changes never get overwritten by a saved snapshot.
struct ChangeRecord: Codable, Identifiable {
    enum Kind: String, Codable { case add, folder, remove, prune, consolidation, undo }
    var id = UUID()
    var date = Date()
    let kind: Kind
    let added: Set<String>
    let removed: Set<String>
    let previouslyOwned: Set<String>
    let expected: Data
    let identities: [String: String]

    static func identity(_ path: String) -> String? {
        guard inspect(path) == .present else { return nil }
        var statInfo = stat()
        guard lstat(path, &statInfo) == 0, statInfo.st_mode & S_IFMT != S_IFLNK else { return nil }
        return "\(statInfo.st_dev):\(statInfo.st_ino):\(statInfo.st_birthtimespec.tv_sec):\(statInfo.st_birthtimespec.tv_nsec)"
    }
    static func capture(_ paths: Set<String>) -> [String: String] {
        var result = [String: String]()
        for path in paths { result[path] = identity(path) }
        return result
    }
    let complete: Bool
    var reverses: UUID?
    var paths: Set<String> { added.union(removed) }

    static func digest(_ paths: Set<String>) -> Data {
        Data(SHA256.hash(data: Data(paths.sorted().joined(separator: "\0").utf8)))
    }

    init(kind: Kind, before: Set<String>, after: Set<String>, owned: Set<String>,
         adding: Set<String>, removing: Set<String>, success: Bool, reverses: UUID? = nil, identities: [String: String] = [:]) {
        self.kind = kind
        self.identities = identities
        added = after.subtracting(before).intersection(adding)
        removed = before.subtracting(after).intersection(removing)
        previouslyOwned = removed.intersection(owned)
        expected = Self.digest(after)
        complete = success && added == adding && removed == removing &&
            after == before.union(adding).subtracting(removing)
        self.reverses = reverses
    }

    func matches(_ fixed: Set<String>) -> Bool {
        complete && !paths.isEmpty && expected == Self.digest(fixed) &&
        added.isSubset(of: fixed) && removed.isDisjoint(with: fixed) &&
        ((kind == .remove && added.isEmpty) || ((kind == .folder || kind == .add) && removed.isEmpty))
    }

    // A record is never authorization. Rebuild the inverse from current
    // candidates, and pass it through the same app and helper validation.
    func inverse(in snapshot: Snapshot, home: String = Engine.home) throws -> [(Action, Set<String>)] {
        guard matches(snapshot.fixed),
              paths.allSatisfy({ $0.hasPrefix(home + "/") && inspect($0) == .present })
        else { throw Failure.changed }
        if !added.isEmpty { return [(.remove, added)] }
        guard removed.allSatisfy({ identities[$0] != nil && identities[$0] == Self.identity($0) }),
              ExclusionPolicy.outermost(removed) == removed else { throw Failure.changed }
        let tools = removed.intersection(snapshot.candidates)
        let folders = removed.subtracting(tools)
        guard tools.allSatisfy({ snapshot.canRegister($0, home: home) }),
              folders.isSubset(of: snapshot.availableFolders),
              folders.allSatisfy({ !ExclusionPolicy.tool($0, home: home, full: true) &&
                Engine.allowedFolder($0, home: home, protected: snapshot.protected) })
        else { throw Failure.protectedTree }
        return [(Action.add, tools), (.folder, folders)].filter { !$0.1.isEmpty }
    }
}

struct ChangeHistory: Codable {
    private(set) var entries: [ChangeRecord] = []
    mutating func append(_ record: ChangeRecord) {
        guard !record.paths.isEmpty else { return }
        entries.insert(record, at: 0)
        entries = Array(entries.prefix(50))
    }

    var latest: ChangeRecord? {
        let reversed = Set(entries.filter(\.complete).compactMap(\.reverses))
        return entries.first { $0.reverses == nil && !reversed.contains($0.id) }
    }

    static let key = "localExclusionHistory.v1"
    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }
    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
