import SwiftUI

@main
struct Optimizer: App {
    @StateObject private var model = Model()
    var body: some Scene {
        Window("TimeMachineSift", id: "main") {
            WindowContent(model: model)
                .frame(minWidth: 860, minHeight: 570)
                .task { model.start() }
        }
        .defaultSize(width: 1040, height: 710)
    }
}

struct WindowContent: View {
    @ObservedObject var model: Model
    @State private var confirming = false
    @State private var consolidation: ProjectConsolidation?
    @State private var autoPrompt = false
    private func t(_ ja: String, _ en: String, _ zh: String) -> String { model.t(ja, en, zh) }
    private var profile: String { model.full ? t("フル", "Full", "完整") : t("標準", "Standard", "标准") }

    var body: some View {
        NavigationSplitView {
            List(selection: $model.page) {
                ForEach(Page.allCases) { page in
                    Label(page.title(model.language), systemImage: page.icon).tag(page)
                }
            }
            .navigationSplitViewColumnWidth(min: 175, ideal: 195)
            .safeAreaInset(edge: .bottom) {
                Label(profile, systemImage: "slider.horizontal.3")
                    .foregroundStyle(.secondary).padding()
            }
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if model.page != .settings && model.page != .diagnostics && !model.helperReady {
                    Button(t("除外変更には管理者ヘルパーの設定が必要です", "Set up the helper to change exclusions", "请先设置管理员辅助程序"),
                           systemImage: "lock.shield") { model.page = .settings }.padding(.top, 10)
                }
                if !model.notice.isEmpty {
                    ViewThatFits(in: .vertical) {
                        Text(model.notice).fixedSize(horizontal: false, vertical: true)
                        ScrollView { Text(model.notice).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    .frame(maxHeight: 110, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary).padding().textSelection(.enabled)
                }
                if model.full {
                    Label(t("フルでは Claude Code の projects 全体（会話・メモリを含む）、作業ツリー、状態DBも候補になります。",
                            "Full includes all of ~/.claude/projects (chats and memory), worktrees and state databases.", "完整模式包含整个 Claude Code projects 文件夹（含对话和记忆）、工作树和状态数据库。"),
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding()
                }
                if model.page == .diagnostics {
                    DiagnosticsView(model: model)
                } else if model.page == .settings {
                    settings
                } else if let report = model.report {
                    if model.page == .overview { overview(report) }
                    else if model.page == .history { HistoryView(model: model, report: report) }
                    else {
                        if model.full, model.page == .candidates, let plan = ProjectConsolidation(snapshot: report) {
                            Button(t("Claude Code の個別除外を統合…", "Consolidate Claude Code exclusions…", "合并 Claude Code 排除项…")) {
                                consolidation = plan
                            }.disabled(model.busy || !model.helperReady)
                        }
                        PathList(model: model, report: report, confirming: $confirming)
                    }
                } else if model.busy {
                    ProgressView(t("除外設定と保護対象を確認中…", "Checking exclusions and protected paths…", "正在检查排除设置和受保护项目…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Button(t("再試行", "Retry", "重试")) { model.scan() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .bottom) {
                if let message = model.success {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(.title3).accessibilityHidden(true)
                        Text(message).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        Button {
                            model.success = nil
                        } label: {
                            Image(systemName: "xmark").frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("閉じる", "Dismiss", "关闭"))
                    }
                    .padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 9)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.15)) }
                    .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
                    .padding(.horizontal, 16).padding(.bottom, 58)
                    .task(id: message) {
                        AccessibilityNotification.Announcement(message).post()
                        do { try await Task.sleep(for: .seconds(4)) } catch { return }
                        if model.success == message { model.success = nil }
                    }
                }
            }
            .navigationTitle(model.page.title(model.language))
            .toolbar {
                if model.page != .diagnostics {
                ToolbarItem(placement: .primaryAction) {
                    Button(t("再スキャン", "Refresh", "重新扫描"), systemImage: "arrow.clockwise") {
                        model.scan()
                    }
                    .labelStyle(.iconOnly)
                    .help(t("再スキャン", "Refresh", "重新扫描"))
                    .keyboardShortcut("r")
                    .disabled(model.busy || model.measuring)
                }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.checkAccess()
            model.helperReady = HelperClient.ready
        }
        .sheet(item: $model.guide) { guide in
            AccessGuide(model: model, tutorial: guide == .tutorial)
        }
        .sheet(item: $consolidation) { plan in
            VStack(alignment: .leading, spacing: 12) {
                Text(t("Claude Code の除外統合", "Consolidate Claude Code exclusions", "合并 Claude Code 排除项")).font(.title2.bold())
                Text(plan.parent).textSelection(.enabled)
                Text(t("会話・メモリを含むフォルダ全体の除外を確認後、以下の個別登録だけを解除します。",
                       "After verifying exclusion of the entire folder including chats and memory, only these registrations will be removed.",
                       "确认整个文件夹（包括对话和记忆）已排除后，仅移除以下单独登记。"))
                List(plan.children.sorted(), id: \.self) { Text($0).textSelection(.enabled) }
                HStack {
                    Button(t("キャンセル", "Cancel", "取消")) { consolidation = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(t("統合（\(plan.children.count) 件）", "Consolidate \(plan.children.count) entries", "合并 \(plan.children.count) 项")) {
                        consolidation = nil
                        model.change(plan.children, action: .remove, plan: plan)
                    }.buttonStyle(.borderedProminent)
                }
            }.padding(24).frame(width: 640, height: 460)
        }
        .sheet(isPresented: $confirming) {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.action == .add || model.action == .folder ? t("除外登録の確認", "Exclude from backups", "确认添加排除项")
                     : t("除外解除の確認", "Remove fixed exclusions", "确认移除排除项")).font(.title2.bold())
                Text(model.action == .add || model.action == .folder
                     ? t("以下のデータは今後のバックアップから除外されます。", "Future backups will exclude these items.", "以下数据将不再纳入今后的备份。")
                     : t("同じ場所に再作成されたデータもバックアップ対象になり得ます。",
                         "Future backups may include data recreated at these paths.", "在相同路径重新创建的数据可能会纳入备份。"))
                if model.access != .readable {
                    AccessControls(model: model)
                }
                List(model.selection.sorted(), id: \.self) { Text($0).textSelection(.enabled) }
                HStack {
                    Button(t("キャンセル", "Cancel", "取消")) { confirming = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(model.action == .add || model.action == .folder
                           ? t("除外登録（\(model.selection.count) 件）", "Add \(model.selection.count) exclusions", "添加排除项（\(model.selection.count) 项）")
                           : t("除外解除（\(model.selection.count) 件）", "Remove \(model.selection.count) exclusions", "移除排除项（\(model.selection.count) 项）")) {
                        confirming = false
                        model.change(model.selection, action: model.action)
                    }.buttonStyle(.borderedProminent).disabled(model.access == .denied)
                }
            }.padding(24).frame(width: 620, height: 460)
        }
    }

    private var settings: some View {
        Form {
            HelperSettings(model: model)
            Section(t("フルディスクアクセス", "Full Disk Access", "完全磁盘访问权限")) {
                AccessControls(model: model)
                Button(t("チュートリアル", "Tutorial", "使用教程")) { model.guide = .tutorial }
            }
            Section(t("スキャン", "Scan", "扫描")) {
                Picker(t("プロファイル", "Profile", "扫描模式"), selection: $model.full) {
                    Text(t("標準", "Standard", "标准")).tag(false)
                    Text(t("フル", "Full", "完整")).tag(true)
                }.onChange(of: model.full) { _,_ in model.scan() }
                Text(t("標準は主にキャッシュとログを候補にします。フルでは Claude Code の projects 全体（プロジェクト別メモリを含む）、会話履歴、状態管理DB、作業ツリー、Cursor拡張機能なども候補に加えます。起動時は標準に戻ります。",
                       "Standard focuses on caches and logs. Full also suggests all of ~/.claude/projects (including project memory), conversations, state databases, worktrees and Cursor extensions. The app starts in Standard.", "标准模式主要列出缓存和日志。完整模式还包括整个 Claude Code projects 文件夹（含项目记忆）、对话记录、状态数据库、工作树和 Cursor 扩展。启动时恢复标准模式。"))
                    .foregroundStyle(.secondary)
            }
            Section(t("存在しないパスの整理", "Cleanup of missing paths", "清理不存在的路径")) {
                Picker(t("動作", "Mode", "操作"), selection: Binding(get: { model.mode }, set: { value in
                    if value == .automatic { autoPrompt = true } else { model.mode = value }
                })) {
                    Text(t("確認後解除", "Review and remove", "确认后移除")).tag(Cleanup.confirm)
                    Text(t("自動解除", "Automatic", "自动移除")).tag(Cleanup.automatic)
                }
                Text(t("自動解除は、このアプリの「開発ツール」からホーム内に登録した除外のみ対象です。スキャン時に管理者認証が必要になる場合があります。",
                       "Automatic cleanup covers only Developer tools entries added by this app under your home. Scans may request administrator authorization.", "仅自动移除本应用通过“开发工具”添加的用户主目录内的排除项。扫描时可能需要管理员授权。"))
                    .foregroundStyle(.secondary)
            }
            Picker(t("言語", "Language", "语言"), selection: $model.language) {
                Text("English").tag(AppLanguage.en)
                Text("简体中文").tag(AppLanguage.zh)
                Text("日本語").tag(AppLanguage.ja)
            }
        }.formStyle(.grouped).disabled(model.busy || model.measuring)
            .alert(t("自動解除の確認", "Enable automatic cleanup?", "确认启用自动移除"), isPresented: $autoPrompt) {
                Button(t("有効化", "Enable", "启用")) { model.mode = .automatic }
                Button(t("キャンセル", "Cancel", "取消"), role: .cancel) {}
            } message: {
                Text(t("次回以降のスキャン時に、アプリが登録した存在しないパスの除外を解除します。",
                       "Starting with the next scan, missing paths registered by this app will have their exclusions removed.", "从下次扫描开始，自动移除由本应用添加且路径已不存在的排除项。"))
            }
    }

    private func overview(_ report: Snapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 18) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TimeMachineSift").font(.title.bold())
                        Text(t("プロファイル · \(profile)", "Profile · \(profile)", "扫描模式 · \(profile)")).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack(spacing: 12) {
                    metric(.registered, report.fixed.count, .blue)
                    metric(.cleanup, report.stale.count, .orange)
                    metric(.protection, report.protected.count, .teal)
                }
                if !report.hasNoWarnings {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(t("開発ツールの確認事項", "Developer tools to review", "需检查的开发工具"),
                                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).bold()
                            Text(t("保護警告 \(report.warnings.count) 件、確認できない候補 \(report.needsReview.count) 件",
                                   "\(report.warnings.count) protection warnings, \(report.needsReview.count) unsafe candidates", "保护警告 \(report.warnings.count) 项，无法确认的候选项 \(report.needsReview.count) 项"))
                            Button(t("理由と対処方法", "Reasons and next steps", "原因与处理方法")) { model.page = .protection }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }
                Button { model.page = .folders } label: {
                    let count = report.availableFolders.intersection(report.suggestions.keys).count
                    Label(t("おすすめの除外候補（\(count) 件）", "Review \(count) suggested exclusions", "推荐排除项（\(count) 项）"),
                          systemImage: "folder.badge.plus")
                }.buttonStyle(.borderedProminent)
                HStack {
                    Text(t("除外済み候補のディスク使用量", "Disk usage of excluded candidates", "已排除候选项的磁盘用量"))
                    Spacer()
                    if model.measuring { Button(t("計測停止", "Stop", "停止计算")) { model.stopMeasuring() } }
                    else if let size = model.size { Text(size).bold() }
                    else { Button(t("計測", "Measure", "计算")) { model.measure() } }
                }
                Divider()
                Text(t("アプリ・ツール別の新規候補", "New candidates by app and tool", "按应用和工具分类的新增候选项")).font(.headline)
                let folders = Set(report.suggestions.keys).subtracting(report.candidates)
                let apps = folders.filter { path in
                    report.suggestions[path] != .build && report.suggestions[path] != .package &&
                        report.groupName(path) != "Visual Studio Code"
                }
                candidateRows(t("一般アプリ・同期フォルダ", "Apps and synced folders", "常用应用与同步文件夹"),
                              paths: apps, pending: report.availableFolders, page: .folders, report: report)
                candidateRows(t("ビルド・パッケージ", "Builds and packages", "构建与软件包"),
                              paths: folders.subtracting(apps), pending: report.availableFolders, page: .folders, report: report)
                candidateRows(t("開発ツール・システム", "Developer tools and system", "开发工具与系统"),
                              paths: report.candidates, pending: report.pending.filter { report.canRegister($0) }, page: .candidates, report: report)
            }.padding(26)
        }
    }

    @ViewBuilder
    private func candidateRows(_ title: String, paths: Set<String>, pending: Set<String>,
                               page: Page, report: Snapshot) -> some View {
        let groups = Dictionary(grouping: paths, by: report.groupName)
        let counts = groups.mapValues { pending.intersection($0).count }
        let names = counts.keys.sorted {
            let a = counts[$0, default: 0]
            let b = counts[$1, default: 0]
            return a == b ? $0 < $1 : a > b
        }
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.subheadline.bold()).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 20)], spacing: 4) {
                    ForEach(names, id: \.self) { name in
                        Button {
                            model.page = page
                            model.filter = name
                        } label: {
                            HStack {
                                Text(name)
                                Spacer()
                                Text("\(counts[name, default: 0])").monospacedDigit()
                                    .foregroundStyle(counts[name] == 0 ? Color.secondary : Color.accentColor)
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func metric(_ page: Page, _ value: Int, _ tint: Color) -> some View {
        Button { model.page = page } label: {
            VStack(alignment: .leading, spacing: 10) {
                Label(page.title(model.language), systemImage: page.icon).foregroundStyle(tint)
                Text(value, format: .number).font(.system(size: 30, weight: .semibold, design: .rounded))
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
}
