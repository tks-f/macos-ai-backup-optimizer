import SwiftUI

struct HistoryView: View {
    @ObservedObject var model: Model
    let report: Snapshot
    @State private var pending: ChangeRecord?
    private func t(_ ja: String, _ en: String, _ zh: String) -> String { model.t(ja, en, zh) }

    private func title(_ item: ChangeRecord) -> String {
        switch item.kind {
        case .add: return t("開発ツールの除外登録", "Developer exclusions", "排除开发工具")
        case .folder: return t("フォルダの除外登録", "Folder exclusions", "排除文件夹")
        case .remove: return t("除外解除", "Removed exclusions", "移除排除项")
        case .prune: return t("不要な除外の整理", "Cleanup", "清理排除项")
        case .consolidation: return t("Claude Code の除外統合", "Claude Code consolidation", "Claude Code 排除合并")
        case .undo: return t("取り消し", "Undo", "撤销")
        }
    }

    private func details(_ item: ChangeRecord) -> some View {
        ForEach(item.paths.sorted(), id: \.self) { path in
            HStack(alignment: .top) {
                Text(item.added.contains(path) ? t("登録", "Added", "添加") : t("解除", "Removed", "移除"))
                    .font(.caption.bold()).foregroundStyle(.secondary)
                Text((path as NSString).abbreviatingWithTildeInPath).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    var body: some View {
        let latest = model.history.latest
        let reversed = Set(model.history.entries.filter(\.complete).compactMap(\.reverses))
        VStack(alignment: .leading, spacing: 0) {
            Text(t("このMacに直近50件の操作を保存します。直近の登録・解除は、現在の設定と安全性を確認してから取り消せます。",
                   "The last 50 operations are stored on this Mac. Undo checks the latest change against current settings and safety rules.",
                   "此 Mac 保存最近 50 次操作。撤销最近一次登记或移除前会检查当前设置和安全性。"))
                .foregroundStyle(.secondary).padding()
            if model.history.entries.isEmpty {
                ContentUnavailableView(t("変更履歴はありません", "No changes yet", "暂无更改"), systemImage: "clock.arrow.circlepath",
                    description: Text(t("このバージョン以降の操作が表示されます。", "Changes made from this version onward will appear here.", "此处显示从此版本开始的操作。")))
            } else {
                List(model.history.entries) { item in
                    DisclosureGroup {
                        details(item)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title(item)).fontWeight(.medium)
                                Text(item.date.formatted(date: .abbreviated, time: .standard) + " · " +
                                     t("\(item.paths.count)件", "\(item.paths.count) items", "\(item.paths.count) 项"))
                                    .font(.caption).foregroundStyle(.secondary)
                                if !item.complete {
                                    Text(t("一部反映または結果未確認。確認できた差分のみ表示。", "Incomplete or uncertain. Only observed differences shown.", "部分完成或结果未确认。仅显示已检测到的变化。")).foregroundStyle(.orange)
                                } else if reversed.contains(item.id) {
                                    Text(t("取り消し済み", "Undone", "已撤销")).foregroundStyle(.secondary)
                                } else if item.kind == .prune || item.kind == .consolidation {
                                    Text(t("整理・統合は取り消せません。", "Cleanup and consolidation cannot be undone.", "清理和合并无法撤销。")).foregroundStyle(.secondary)
                                } else if latest?.id == item.id && !item.matches(report.fixed) {
                                    Text(t("除外設定が変わったため取り消せません。", "Exclusions changed. Undo unavailable.", "排除设置已改变，无法撤销。")).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            if item.id == latest?.id && item.matches(report.fixed) {
                                Button(t("元に戻す…", "Undo…", "撤销…"), systemImage: "arrow.uturn.backward") {
                                    pending = item
                                }.buttonStyle(.bordered).disabled(model.busy || !model.helperReady)
                            }
                        }.padding(.vertical, 7)
                    }
                }.listStyle(.inset)
            }
        }.sheet(item: $pending) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text(t("取り消しの確認", "Confirm undo", "确认撤销")).font(.title2.bold())
                Text(item.kind == .remove
                    ? t("以下を再びバックアップから除外します。フル専用の項目は先にフルを選択してください。", "Exclude these items again. Select Full first for Full-only paths.", "将再次排除以下项目。仅限完整模式的项目请先选择完整模式。")
                    : t("以下の固定除外を解除します。他の除外設定は維持されます。", "Remove these fixed exclusions. Other rules still apply.", "移除以下固定排除项。其他规则仍然有效。"))
                List(item.paths.sorted(), id: \.self) { Text($0).textSelection(.enabled) }
                HStack {
                    Button(t("キャンセル", "Cancel", "取消")) { pending = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(t("元に戻す（\(item.paths.count)件）", "Undo (\(item.paths.count))", "撤销（\(item.paths.count) 项）")) {
                        pending = nil
                        model.change(item.paths, action: item.kind == .remove ? .add : .remove, undo: item)
                    }.buttonStyle(.borderedProminent).disabled(model.busy || !model.helperReady)
                }
            }.padding(20).frame(width: 540, height: 370)
        }
    }
}
