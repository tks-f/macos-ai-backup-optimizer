import SwiftUI

enum AppLanguage: String, CaseIterable {
    case en, zh = "zh-Hans", ja

    static func initial(_ defaults: UserDefaults = .standard) -> Self {
        if let code = defaults.string(forKey: "appLanguage"), let saved = Self(rawValue: code) { return saved }
        if let old = defaults.object(forKey: "useJapanese") as? Bool { return old ? .ja : .en }
        let locale = Locale.preferredLanguages.first ?? "en"
        if locale.hasPrefix("zh") { return .zh }
        return locale.hasPrefix("ja") ? .ja : .en
    }

    func text(_ ja: String, _ en: String, _ zh: String) -> String {
        switch self { case .ja: return ja; case .en: return en; case .zh: return zh }
    }
}

enum Page: Int, CaseIterable, Identifiable {
    case overview, folders, candidates, registered, cleanup, protection, history, diagnostics, settings
    var id: Int { rawValue }
    var icon: String {
        ["square.grid.2x2", "folder.badge.plus", "plus.circle", "externaldrive", "sparkles",
         "checkmark.shield", "clock.arrow.circlepath", "stethoscope", "gearshape"][rawValue]
    }
    func title(_ language: AppLanguage) -> String {
        switch self {
        case .overview: return language.text("概要", "Overview", "概览")
        case .folders: return language.text("除外フォルダ", "Excluded folders", "排除文件夹")
        case .candidates: return language.text("開発ツール", "Developer tools", "开发工具")
        case .registered: return language.text("登録済み除外", "Fixed exclusions", "已登记的排除项")
        case .cleanup: return language.text("不要な除外", "Cleanup", "无效排除项")
        case .protection: return language.text("保護対象", "Protection", "受保护项目")
        case .history: return language.text("変更履歴", "History", "更改历史")
        case .diagnostics: return language.text("バックアップ診断", "Diagnostics", "备份诊断")
        case .settings: return language.text("設定", "Settings", "设置")
        }
    }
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
    @Published var capacity = Capacity()
    @Published var history = ChangeHistory.load()
    private var measurement: Task<Void, Never>?
    @Published var size: String?
    @Published var notice = ""
    @Published var success: String?
    @Published var helperReady = HelperClient.ready
    @Published var full = false
    @Published var access = DiskAccess.unknown
    @Published var guide: Guide?
    private var started = false

    enum Guide: String, Identifiable {
        case tutorial, permission
        var id: String { rawValue }
    }

    func start() {
        guard !started else { return }
        started = true
        checkAccess()
        if !UserDefaults.standard.bool(forKey: "tutorialSeen") { guide = .tutorial }
        scan(allowAuto: guide == nil)
    }

    func checkAccess() { access = DiskAccess.check() }

    private var custom = Set<String>()
    @Published var language = AppLanguage.initial() {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "appLanguage") }
    }
    @Published var mode = Cleanup(saved: UserDefaults.standard.string(forKey: "cleanup")) {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "cleanup")
            selection = []
        }
    }

    func t(_ ja: String, _ en: String, _ zh: String) -> String { language.text(ja, en, zh) }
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

    func normalized(_ paths: Set<String>) -> Set<String> {
        action == .folder || action == .add ? ExclusionPolicy.outermost(paths) : paths
    }

    func isCovered(_ path: String) -> Bool {
        (action == .folder || action == .add) && selection.contains { path.hasPrefix($0 + "/") }
    }

    func chooseFolders() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = true
        picker.resolvesAliases = false
        picker.directoryURL = URL(fileURLWithPath: Engine.home)
        picker.prompt = t("候補追加", "Add to list", "添加到候选列表")
        guard picker.runModal() == .OK else { return }
        custom.formUnion(picker.urls.map(\.path))
        query = ""
        filter = ""
        scan(allowAuto: false)
    }

    func scan(allowAuto: Bool = true, message: String = "", verified: Bool = false) {
        guard !busy, let script = Bundle.main.path(forResource: "timemachine-exclusions", ofType: "sh")
        else { notice = t("スキャンを開始できません。", "Cannot start scan.", "无法开始扫描。"); return }
        busy = true
        selection = []
        measurement?.cancel()
        measuring = false
        capacity = Capacity()
        size = nil
        report = nil
        success = nil
        notice = verified ? "" : message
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
                if verified { success = message }
                if allowAuto && helperReady && !cleanup.isEmpty { change(cleanup, action: .prune) }
            } catch {
                busy = false
                notice = (message.isEmpty ? "" : message + "\n") + t("読み取りに失敗しました。フルディスクアクセスとTime Machineの設定を確認してください。",
                           "Scan failed. Check Full Disk Access and Time Machine settings.", "读取失败。请检查完全磁盘访问权限和时间机器设置。")
            }
        }
    }

    func change(_ paths: Set<String>, action: Action, plan: ProjectConsolidation? = nil, undo: ChangeRecord? = nil) {
        guard !busy, let snapshot = report, !paths.isEmpty else { return }
        stopMeasuring()
        if let undo {
            guard undo.id == history.latest?.id, undo.matches(snapshot.fixed), paths == undo.paths,
                  action == (undo.kind == .remove ? .add : .remove) else { return }
        }
        let paths = undo == nil && (action == .add || action == .folder) ? ExclusionPolicy.outermost(paths) : paths
        checkAccess()
        guard HelperClient.ready else { helperReady = false; page = .settings; return }
        if access == .denied {
            guide = .permission
            return
        }
        busy = true
        selection = []
        notice = ""
        success = nil
        let priorOwned = owned
        let adding = action == .add || action == .folder
        let kind: ChangeRecord.Kind
        if undo != nil { kind = .undo }
        else if plan != nil { kind = .consolidation }
        else {
            switch action {
            case .add: kind = .add
            case .folder: kind = .folder
            case .prune: kind = .prune
            case .remove: kind = .remove
            }
        }
        let additions: Set<String> = plan.map { snapshot.fixed.contains($0.parent) ? [] : [$0.parent] } ?? (adding ? paths : [])
        let removals: Set<String> = adding ? [] : paths
        var identities = [String: String]()
        func record(_ current: Set<String>, success: Bool) {
            history.append(ChangeRecord(kind: kind, before: snapshot.fixed, after: current,
                owned: priorOwned, adding: additions, removing: removals, success: success, reverses: undo?.id, identities: identities))
            history.save()
        }
        Task {
            var completed = Set<String>()
            var attempted = false
            do {
                guard try await Task.detached(operation: { try Engine.fixed() }).value == snapshot.fixed else {
                    throw Failure.changed
                }
                if let plan {
                    guard full, plan.children == paths, plan.original == snapshot.fixed,
                          let current = ProjectConsolidation(snapshot: snapshot),
                          current.children == paths, current.parent == plan.parent else { throw Failure.changed }
                    attempted = true
                    try await Task.detached {
                        try plan.perform(snapshot: snapshot) { batch, operation in
                            try Engine.apply(batch, action: operation, snapshot: snapshot, covered: operation != .add)
                        }
                    }.value
                    let final = try await Task.detached { try Engine.fixed() }.value
                    record(final, success: true)
                    if !plan.original.contains(plan.parent) { owned.insert(plan.parent) }
                    owned.subtract(paths)
                    busy = false
                    scan(allowAuto: false, message: t("projects の除外を確認し、個別登録 \(paths.count) 件を解除しました。",
                         "Verified projects exclusion and removed \(paths.count) entries.", "已确认 projects 排除并移除 \(paths.count) 项。"), verified: true)
                    return
                }
                if kind == .remove {
                    identities = await Task.detached { ChangeRecord.capture(removals) }.value
                }
                let source: Snapshot
                let operations: [(Action, Set<String>)]
                if let undo {
                    guard let script = Bundle.main.path(forResource: "timemachine-exclusions", ofType: "sh")
                    else { throw Failure.unavailable }
                    source = try await Task.detached {
                        let custom = undo.removed.filter {
                            !ExclusionPolicy.tool($0, home: Engine.home, full: true) &&
                            ExclusionPolicy.folderLocation($0, home: Engine.home)
                        }
                        return try Engine.scan(script: script, full: snapshot.full, custom: custom)
                    }.value
                    operations = try await Task.detached { try undo.inverse(in: source) }.value
                } else {
                    source = snapshot
                    operations = [(action, paths)]
                }
                var expected = snapshot.fixed
                for (operation, group) in operations {
                    let items = group.sorted()
                    for start in stride(from: 0, to: items.count, by: 100) {
                        let batch = Set(items.dropFirst(start).prefix(100))
                        let baseline = expected
                        attempted = true
                        try await Task.detached {
                            try Engine.apply(batch, action: operation, snapshot: source, expected: baseline)
                        }.value
                        completed.formUnion(batch)
                        if adding { expected.formUnion(batch) } else { expected.subtract(batch) }
                        if let undo { owned.formUnion(batch.intersection(undo.previouslyOwned)) }
                        else if operation == .add { owned.formUnion(batch) }
                        if !adding { owned.subtract(batch) }
                    }
                }
                let current = try await Task.detached { try Engine.fixed() }.value
                guard attempted, current == expected else { throw Failure.verification }
                record(current, success: true)
                let count = completed.count
                var verified = true
                var message: String
                switch action {
                case .folder:
                    message = t("フォルダ\(count)件を除外に登録しました", "Excluded \(count) folder\(count == 1 ? "" : "s")", "已排除 \(count) 个文件夹")
                case .add:
                    message = t("\(count)件を除外に登録しました", "Added \(count) exclusion\(count == 1 ? "" : "s")", "已添加 \(count) 个排除项")
                case .prune:
                    message = t("存在しないパスの除外を\(count)件解除しました", "Cleared exclusions for \(count) missing path\(count == 1 ? "" : "s")", "已移除 \(count) 个失效路径的排除项")
                case .remove:
                    let removed = completed
                    let remaining = await Task.detached { try? Engine.excluded(removed) }.value
                    message = t("固定パスの除外を \(removed.count) 件解除しました。", "Removed \(removed.count) fixed exclusions.", "已移除 \(removed.count) 个固定路径排除项。")
                    verified = remaining?.isEmpty == true
                    if let remaining, !remaining.isEmpty {
                        message += t(" 親フォルダなどの別の設定で除外中の項目があります。", " Other exclusions still apply.", " 部分项目仍因父文件夹等其他设置被排除。")
                        message += "\n" + remaining.sorted().joined(separator: "\n")
                    } else if remaining == nil {
                        message += t(" 解除後のバックアップ対象状態を確認できませんでした。", " Effective status could not be verified.", " 无法确认移除后的备份状态。")
                    }
                }
                if undo != nil && verified {
                    message = t("\(count)件の変更を元に戻しました", "Undid changes to \(count) items", "已撤销 \(count) 项更改")
                }
                busy = false
                scan(allowAuto: false, message: message, verified: verified)
            } catch {
                let reason: String
                switch error {
                case Failure.protectedTree:
                    reason = t("Git・AI設定などの保護対象を含むか、フォルダ内の確認ができません。", "The folder contains protected project data or could not be fully inspected.", "文件夹包含受保护的项目数据，或无法完成检查。")
                case Failure.helper:
                    helperReady = HelperClient.ready
                    reason = t("管理者ヘルパーの署名・登録・承認状態を確認してください。", "Check the helper signature, registration and approval.", "请检查辅助程序的签名、注册和批准状态。")
                case Failure.helperAccess:
                    reason = t("macOS がヘルパーのフルディスクアクセスを拒否しました。", "macOS denied Full Disk Access to the helper.", "macOS 拒绝了辅助程序的完全磁盘访问权限。")
                case Failure.timedOut:
                    reason = t("結果未確認。再実行前に登録状態を確認してください。", "Result unknown. Check registrations before retrying.", "未确认结果，请在重试前检查登记。")
                case Failure.verification:
                    reason = t("設定の反映を確認できませんでした。再スキャン結果を確認してください。", "Could not verify the change. Review the rescan.", "无法验证设置是否生效。请查看重新扫描的结果。")
                case Failure.changed:
                    reason = t("選択後に状態が変わりました。再選択してください。", "The selection changed. Review and select again.", "所选项目的状态已更改。请重新选择。")
                default:
                    reason = t("状態の確認に失敗しました。アクセス権を確認してください。", "Could not check status. Check access permissions.", "无法确认状态。请检查访问权限。")
                }
                let current = await Task.detached { try? Engine.fixed() }.value
                let summary: String
                if let current {
                    if attempted { record(current, success: false) }
                    let progress = ChangeProgress(requested: paths, action: action, fixed: current)
                    let n = progress.reflected, total = paths.count
                    summary = t("固定登録の反映状況：全\(total)件中\(n)件。", "Fixed entries in the requested state: \(n) of \(total).", "固定登记已生效 \(n)/\(total) 项。")
                } else {
                    summary = t("確認済み \(completed.count) 件。残りは未確認です。", "Verified \(completed.count) entries. Remaining results unknown.", "已验证 \(completed.count) 项，其余结果未知。")
                }
                busy = false
                scan(allowAuto: false, message: summary + " " + reason)
            }
        }
    }

    func measure(_ requested: Set<String>? = nil) {
        guard let snapshot = report, !busy, !measuring else { return }
        let paths = requested ?? ExclusionPolicy.outermost(snapshot.candidates.intersection(snapshot.excluded)
            .subtracting(snapshot.unsafe))
        guard !paths.isEmpty else { return }
        measuring = true
        measurement = Task {
            defer { if !Task.isCancelled { measuring = false } }
            for path in paths.sorted() {
                guard !Task.isCancelled else { return }
                let value = await Task.detached(priority: .utility) { () -> Int64? in
                    guard path.hasPrefix(Engine.home + "/"), inspect(path) == .present else { return nil }
                    return try? Engine.bytes([path])
                }.value
                guard !Task.isCancelled else { return }
                capacity.values[path] = value
                if value == nil { capacity.failed.insert(path) } else { capacity.failed.remove(path) }
            }
            if requested == nil {
                size = formattedSize(paths) ?? t("計測できません", "Unavailable", "无法计算")
            }
        }
    }

    func stopMeasuring() {
        measurement?.cancel()
        measuring = false
    }

    func formattedSize(_ paths: Set<String>) -> String? {
        capacity.total(paths).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
    }
}
