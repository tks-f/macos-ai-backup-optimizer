import Foundation

// Compiled into both the GUI and the privileged helper. Paths are never resolved
// through symlinks. The helper does not run a script provided by its caller.
enum ExclusionPolicy {
    static let markers: Set<String> = [
        ".git", ".claude", ".codex", ".gemini", ".cursor", ".grok", ".agents",
        ".worktrees", "worktrees", "claude.md", "agents.md", "gemini.md", ".mcp.json",
        ".claude.json", ".npmrc", ".cursorrules", ".windsurfrules"
    ]

    static func outermost(_ paths: Set<String>) -> Set<String> {
        paths.filter { path in
            var ancestor = (path as NSString).deletingLastPathComponent
            while !ancestor.isEmpty && ancestor != "/" {
                if paths.contains(ancestor) { return false }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    static func folderLocation(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/"), inspect(path) == .present, Engine.isDirectory(path) else { return false }
        let relative = String(path.dropFirst(home.count + 1)).lowercased()
        let roots = ["library", "library/application support", "library/cloudstorage",
                     "library/mobile documents", "library/pnpm"]
        let managed = ["claude", "codex", "cursor", "antigravity"].map { "library/application support/" + $0 } + ["library/pnpm/global"]
        return !roots.contains(relative) &&
            !managed.contains { relative == $0 || relative.hasPrefix($0 + "/") } &&
            !relative.split(separator: "/").contains { markers.contains(String($0)) }
    }

    // Inspect names only. A partial traversal cannot establish that a tree is safe.
    static func safeTree(_ path: String, deadline: DispatchTime) -> Bool {
        var failed = false
        guard inspect(path) == .present, Engine.isDirectory(path),
              let entries = FileManager.default.enumerator(at: URL(fileURLWithPath: path),
                includingPropertiesForKeys: [], options: [], errorHandler: { _, _ in
                    failed = true
                    return false
                }) else { return false }
        for case let entry as URL in entries {
            if DispatchTime.now() >= deadline || markers.contains(entry.lastPathComponent.lowercased()) {
                return false
            }
        }
        return !failed && DispatchTime.now() < deadline && inspect(path) == .present
    }

    private static let standard: Set<String> = {
        var paths: Set<String> = [
            "Library/Caches", "Library/pnpm/store", ".claude/cache/changelog.md", ".claude/debug",
            ".claude/logs", ".claude/statsig", ".codex/log", ".codex/logs", ".codex/models_cache.json",
            ".cursor/cache", ".cursor/logs", ".gemini/cache", ".gemini/logs", ".grok/logs", ".grok/crash"
        ]
        for app in ["Claude", "Cursor", "Codex", "Antigravity", "Codex/Default"] {
            let base = "Library/Application Support/" + app + "/"
            var items = ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache"]
            if app != "Codex/Default" {
                items += ["DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "ShaderCache",
                          "GrShaderCache", "BrowserMetrics", "Crashpad", "logs"]
            }
            if app == "Cursor" || app == "Antigravity" { items.append("CachedData") }
            paths.formUnion(items.map { base + $0 })
        }
        return paths
    }()

    private static let extended: Set<String> = {
        var paths = Set<String>()
        for (root, items) in [
            ".claude": "projects shell-snapshots session-env sessions tasks todos history.jsonl stats-cache.json paste-cache image-cache usage-data worktrees",
            ".codex": "shell_snapshots sessions archived_sessions history.jsonl session_index.jsonl thread-writer-locks app-server-daemon worktrees",
            ".cursor": "chats extensions worktrees",
            ".gemini": "history antigravity/worktrees",
            ".grok": "sessions trace-exports version.json worktrees"
        ] {
            paths.formUnion(items.split(separator: " ").map { root + "/" + $0 })
        }
        for app in ["antigravity", "antigravity-cli", "antigravity-ide"] {
            for item in ["conversations", "conversations_precompact"] { paths.insert(".gemini/" + app + "/" + item) }
        }
        for app in ["Claude", "Codex", "Cursor", "Antigravity", "Codex/Default"] {
            let base = "Library/Application Support/" + app + "/"
            paths.insert(base + "Session Storage")
            if app == "Cursor" || app == "Antigravity" {
                paths.insert(base + "User/workspaceStorage")
                for suffix in ["", ".backup", "-wal", "-shm"] {
                    paths.insert(base + "User/globalStorage/state.vscdb" + suffix)
                }
            }
        }
        return paths
    }()

    static func tool(_ path: String, home: String, full: Bool) -> Bool {
        guard path.hasPrefix(home + "/"), inspect(path) == .present else { return false }
        let relative = String(path.dropFirst(home.count + 1))
        if standard.contains(relative) { return true }
        guard full else { return false }
        if extended.contains(relative) { return true }
        let parts = relative.split(separator: "/")
        if parts.count == 4 {
            if parts[0] == ".cursor" && parts[1] == "projects" && parts[3] == "agent-transcripts" { return true }
            if parts[0] == ".gemini" && parts[1] == "tmp" && parts[3] == "chats" { return true }
        }
        if parts.first == "Development", relative.hasSuffix("/.claude/worktrees") {
            return !parts.dropLast(2).contains { markers.contains($0.lowercased()) }
        }
        return relative.range(of: #"^\.codex/(sqlite/)?(state|logs|thread_history|goals|queue)_[^/]*\.sqlite(-wal|-shm|-journal)?$"#,
                              options: .regularExpression) != nil
    }
}
