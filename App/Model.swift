import SwiftUI

enum Page: Int, CaseIterable, Identifiable {
    case overview, folders, candidates, registered, cleanup, protection, settings
    var id: Int { rawValue }
    var icon: String {
        ["square.grid.2x2", "folder.badge.plus", "plus.circle", "externaldrive", "sparkles",
         "checkmark.shield", "gearshape"][rawValue]
    }
    func title(_ ja: Bool) -> String {
        (ja ? ["概要", "フォルダを除外", "開発ツール", "登録済み除外", "不要な除外", "保護対象", "設定"]
            : ["Overview", "Exclude folders", "Developer tools", "Fixed exclusions", "Cleanup", "Protection", "Settings"])[rawValue]
    }
}

func tool(_ path: String) -> String {
    if path == Engine.home + "/Library/Mobile Documents/com~apple~CloudDocs" { return "iCloud Drive" }
    if path.contains("/Library/CloudStorage/") {
        let account = path.components(separatedBy: "/CloudStorage/").last ?? ""
        for name in ["GoogleDrive", "OneDrive", "Dropbox", "Box"] where account.hasPrefix(name) {
            return name == "GoogleDrive" ? "Google Drive" : name
        }
        return "Cloud"
    }
    let lower = path.lowercased()
    for name in ["Antigravity", "Claude", "Codex", "Cursor", "Gemini", "Grok", "pnpm"] {
        if lower.contains("/." + name.lowercased() + "/") ||
            lower.contains("/" + name.lowercased() + "/") ||
            lower.hasSuffix("/." + name.lowercased()) { return name }
    }
    return "macOS"
}

@MainActor
final class Model: ObservableObject {
    @Published var page = Page.overview {
        didSet { selection = []; query = ""; filter = "" }
    }
    @Published var query = ""
    @Published var filter = ""
    @Published var selection = Set<String>()
    @Published var report: Snapshot?
    @Published var busy = false
    @Published var measuring = false
    @Published var size: String?
    @Published var notice = ""
    @Published var full = false
    private var custom = Set<String>()
    @Published var ja = UserDefaults.standard.object(forKey: "useJapanese") as? Bool
        ?? (Locale.preferredLanguages.first?.hasPrefix("ja") == true) {
        didSet { UserDefaults.standard.set(ja, forKey: "useJapanese") }
    }
    @Published var mode = Cleanup(rawValue: UserDefaults.standard.string(forKey: "cleanup") ?? "") ?? .detect {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "cleanup")
            selection = []
        }
    }

    func t(_ jaText: String, _ en: String) -> String { ja ? jaText : en }
    private var owned: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "ownedPaths") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "ownedPaths") }
    }
    var action: Action {
        switch page {
        case .folders: return .folder
        case .candidates: return .add
        case .cleanup: return .prune
        default: return .remove
        }
    }

    func chooseFolders() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = true
        picker.resolvesAliases = false
        picker.directoryURL = URL(fileURLWithPath: Engine.home)
        picker.prompt = t("候補に追加", "Add to list")
        guard picker.runModal() == .OK else { return }
        custom.formUnion(picker.urls.map(\.path))
        query = ""
        filter = ""
        scan(allowAuto: false)
    }

    func scan(allowAuto: Bool = true) {
        guard !busy, let script = Bundle.main.path(forResource: "timemachine-exclusions", ofType: "sh")
        else { notice = t("スキャンを開始できません。", "Cannot start scan."); return }
        busy = true
        selection = []
        size = nil
        report = nil
        notice = ""
        let profile = full
        let folders = custom
        Task {
            do {
                let result = try await Task.detached {
                    try Engine.scan(script: script, full: profile, custom: folders)
                }.value
                report = result
                owned = owned.intersection(result.fixed)
                let cleanup = result.cleanup(mode, owned: owned, home: Engine.home)
                busy = false
                if allowAuto && !cleanup.isEmpty { change(cleanup, action: .prune) }
            } catch {
                busy = false
                notice = t("読み取りに失敗しました。フルディスクアクセスとTime Machineの設定を確認してください。",
                           "Scan failed. Check Full Disk Access and Time Machine settings.")
            }
        }
    }

    func change(_ paths: Set<String>, action: Action) {
        guard !busy, let snapshot = report, !paths.isEmpty else { return }
        busy = true
        selection = []
        notice = ""
        Task {
            var completed = Set<String>()
            do {
                let items = paths.sorted()
                for start in stride(from: 0, to: items.count, by: 100) {
                    let batch = Set(items.dropFirst(start).prefix(100))
                    try await Task.detached {
                        try Engine.apply(batch, action: action, snapshot: snapshot)
                    }.value
                    completed.formUnion(batch)
                    if action == .add { owned.formUnion(batch) }
                    else { owned.subtract(batch) }
                }
                busy = false
                scan(allowAuto: false)
                notice = t("\(completed.count) 件の変更を確認しました。", "Verified \(completed.count) changes.")
            } catch {
                busy = false
                scan(allowAuto: false)
                notice = t("変更を中断しました。認証、アクセス権、再スキャン結果を確認してください。",
                           "Changes stopped. Check authorization, permissions and the refreshed list.")
            }
        }
    }

    func measure() {
        guard let snapshot = report else { return }
        let paths = snapshot.candidates.intersection(snapshot.excluded).subtracting(snapshot.unsafe)
        measuring = true
        Task {
            let bytes = try? await Task.detached { try Engine.bytes(paths) }.value
            size = bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                ?? t("計測できません", "Unavailable")
            measuring = false
        }
    }
}
