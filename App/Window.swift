import SwiftUI

@main
struct Optimizer: App {
    @StateObject private var model = Model()
    var body: some Scene {
        Window("Time Machine Optimizer", id: "main") {
            WindowContent(model: model)
                .frame(minWidth: 860, minHeight: 570)
                .task { model.scan() }
        }
        .defaultSize(width: 1040, height: 710)
    }
}

struct WindowContent: View {
    @ObservedObject var model: Model
    @State private var confirming = false
    @State private var autoPrompt = false
    private func t(_ ja: String, _ en: String) -> String { model.t(ja, en) }
    private var profile: String { model.full ? t("フル", "Full") : t("標準", "Standard") }

    var body: some View {
        NavigationSplitView {
            List(selection: $model.page) {
                ForEach(Page.allCases) { page in
                    Label(page.title(model.ja), systemImage: page.icon).tag(page)
                }
            }
            .navigationSplitViewColumnWidth(min: 175, ideal: 195)
            .safeAreaInset(edge: .bottom) {
                Label(profile, systemImage: "slider.horizontal.3")
                    .foregroundStyle(.secondary).padding()
            }
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if !model.notice.isEmpty {
                    ViewThatFits(in: .vertical) {
                        Text(model.notice).fixedSize(horizontal: false, vertical: true)
                        ScrollView { Text(model.notice).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    .frame(maxHeight: 110, alignment: .topLeading)
                    .foregroundStyle(.secondary).padding().textSelection(.enabled)
                }
                if model.full {
                    Label(t("フルでは会話履歴、作業ツリー、状態DBも候補になります。",
                            "Full includes conversations, worktrees and state databases."),
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding()
                }
                if model.page == .settings {
                    settings
                } else if let report = model.report {
                    if model.page == .overview { overview(report) }
                    else { PathList(model: model, report: report, confirming: $confirming) }
                } else if model.busy {
                    ProgressView(t("除外設定と保護対象を確認中…", "Checking exclusions and protected paths…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Button(t("再試行", "Retry")) { model.scan() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(model.page.title(model.ja))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(t("再スキャン", "Refresh"), systemImage: "arrow.clockwise") {
                        model.scan()
                    }
                    .labelStyle(.iconOnly)
                    .help(t("再スキャン", "Refresh"))
                    .keyboardShortcut("r")
                    .disabled(model.busy || model.measuring)
                }
            }
        }
        .sheet(isPresented: $confirming) {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.action == .add || model.action == .folder ? t("バックアップから除外", "Exclude from backups")
                     : t("固定パスの除外を解除", "Remove fixed exclusions")).font(.title2.bold())
                Text(model.action == .add || model.action == .folder
                     ? t("以下のデータは今後のバックアップから除外されます。", "Future backups will exclude these items.")
                     : t("同じ場所に再作成されたデータもバックアップ対象になり得ます。",
                         "Future backups may include data recreated at these paths."))
                List(model.selection.sorted(), id: \.self) { Text($0).textSelection(.enabled) }
                HStack {
                    Button(t("キャンセル", "Cancel")) { confirming = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(t("\(model.selection.count) 件を変更", "Change \(model.selection.count) items")) {
                        confirming = false
                        model.change(model.selection, action: model.action)
                    }.buttonStyle(.borderedProminent)
                }
            }.padding(24).frame(width: 600, height: 390)
        }
    }

    private var settings: some View {
        Form {
            Section(t("スキャン", "Scan")) {
                Picker(t("プロファイル", "Profile"), selection: $model.full) {
                    Text(t("標準", "Standard")).tag(false)
                    Text(t("フル", "Full")).tag(true)
                }.onChange(of: model.full) { _,_ in model.scan() }
                Text(t("標準は主にキャッシュとログを候補にします。フルでは会話履歴、状態管理DB、作業ツリー、Cursor拡張機能なども候補に加えます。起動時は標準に戻ります。",
                       "Standard focuses on caches and logs. Full also suggests conversations, state databases, worktrees and Cursor extensions. The app starts in Standard."))
                    .foregroundStyle(.secondary)
            }
            Section(t("存在しないパスの整理", "Cleanup of missing paths")) {
                Picker(t("動作", "Mode"), selection: Binding(get: { model.mode }, set: { value in
                    if value == .automatic { autoPrompt = true } else { model.mode = value }
                })) {
                    Text(t("確認して解除", "Review and remove")).tag(Cleanup.confirm)
                    Text(t("自動解除", "Automatic")).tag(Cleanup.automatic)
                }
                Text(t("自動解除は、このアプリの「開発ツール」からホーム内に登録した除外のみ対象です。スキャン時に管理者認証が必要になる場合があります。",
                       "Automatic cleanup covers only Developer tools entries added by this app under your home. Scans may request administrator authorization."))
                    .foregroundStyle(.secondary)
            }
            Picker(t("言語", "Language"), selection: $model.ja) {
                Text("日本語").tag(true)
                Text("English").tag(false)
            }
        }.formStyle(.grouped).disabled(model.busy || model.measuring)
            .alert(t("自動解除を有効にしますか？", "Enable automatic cleanup?"), isPresented: $autoPrompt) {
                Button(t("有効にする", "Enable")) { model.mode = .automatic }
                Button(t("キャンセル", "Cancel"), role: .cancel) {}
            } message: {
                Text(t("次回以降のスキャン時に、アプリが登録した存在しないパスの除外を解除します。",
                       "Starting with the next scan, missing paths registered by this app will have their exclusions removed."))
            }
    }

    private func overview(_ report: Snapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 18) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 48, weight: .medium))
                        .foregroundStyle(.teal)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Time Machine Optimizer").font(.title.bold())
                        Text(t("プロファイル · \(profile)", "Profile · \(profile)")).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack(spacing: 12) {
                    metric(.registered, report.fixed.count, .blue)
                    metric(.cleanup, report.stale.count, .orange)
                    metric(.protection, report.protected.count, .teal)
                }
                if !report.canAdd {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(t("開発ツールの新規登録を一時停止中", "Developer tool exclusions paused"),
                                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).bold()
                            Text(t("保護警告 \(report.warnings.count) 件、確認できない候補 \(report.unsafe.count) 件",
                                   "\(report.warnings.count) protection warnings, \(report.unsafe.count) unsafe candidates"))
                            Button(t("確認する", "Review")) { model.page = .protection }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }
                Button { model.page = .folders } label: {
                    let count = report.availableFolders.intersection(report.suggestions.keys).count
                    Label(t("おすすめの除外候補 \(count) 件を確認", "Review \(count) suggested exclusions"),
                          systemImage: "folder.badge.plus")
                }.buttonStyle(.borderedProminent)
                HStack {
                    Text(t("除外済み候補のディスク使用量", "Disk usage of excluded candidates"))
                    Spacer()
                    if model.measuring { ProgressView().controlSize(.small) }
                    else if let size = model.size { Text(size).bold() }
                    else { Button(t("計測", "Measure")) { model.measure() } }
                }
                Divider()
                Text(t("アプリ・ツール別の新規候補", "New candidates by app and tool")).font(.headline)
                let folders = Set(report.suggestions.keys).subtracting(report.candidates)
                let apps = folders.filter { path in
                    report.suggestions[path] != .build && report.suggestions[path] != .package &&
                        report.groupName(path) != "Visual Studio Code"
                }
                candidateRows(t("一般アプリ・同期フォルダ", "Apps and synced folders"),
                              paths: apps, pending: report.availableFolders, page: .folders, report: report)
                candidateRows(t("ビルド・パッケージ", "Builds and packages"),
                              paths: folders.subtracting(apps), pending: report.availableFolders, page: .folders, report: report)
                candidateRows(t("開発ツール・システム", "Developer tools and system"),
                              paths: report.candidates, pending: report.pending, page: .candidates, report: report)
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
                Label(page.title(model.ja), systemImage: page.icon).foregroundStyle(tint)
                Text(value, format: .number).font(.system(size: 30, weight: .semibold, design: .rounded))
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
}
