import Foundation

extension Engine {
    // Quote every argument separately. The privileged shell checks again after
    // the authorization prompt, before invoking tmutil on the selected paths.
    static let authorizationScript = """
    on run argv
        set cmd to "/bin/sh -c"
        repeat with arg in argv
            set cmd to cmd & " " & quoted form of (contents of arg)
        end repeat
        do shell script cmd with administrator privileges
    end run
    """

    static let changeScript = #"""
    verb=$1
    expected=$2
    shift 2
    for p do
        q=$p
        while [ -n "$q" ]; do
            [ ! -L "$q" ] || exit 1
            q=${q%/*}
        done
        if [ "$expected" = missing ]; then
            [ ! -e "$p" ] || exit 1
        else
            [ -e "$p" ] || exit 1
        fi
    done
    exec /usr/bin/tmutil "$verb" -p "$@"
    """#

    static func apply(_ paths: Set<String>, action: Action, snapshot: Snapshot) throws {
        let adding = action == .add || action == .folder
        let protected = snapshot.protected.subtracting(snapshot.warnings)
        if adding {
            guard try excluded(protected.union(paths)).isEmpty else { throw Failure.changed }
        }
        try commit(paths, action: action, snapshot: snapshot, read: fixed) { selected, adding in
            let args = ["-e", authorizationScript, "--", changeScript, "optimizer",
                        adding ? "addexclusion" : "removeexclusion",
                        action == .prune ? "missing" : "present"] + selected
            do { _ = try run("/usr/bin/osascript", args) }
            catch { throw Failure.denied }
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
            let output = try run("/usr/bin/du", ["-skx"] + group)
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
