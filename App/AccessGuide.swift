import SwiftUI

struct AccessControls: View {
    @ObservedObject var model: Model
    @State private var failed = false

    private func t(_ ja: String, _ en: String, _ zh: String) -> String {
        model.t(ja, en, zh)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.access {
            case .readable:
                Label(t("Time Machine 設定の読み取り可能", "Time Machine preferences readable", "时间机器设置可读取"),
                      systemImage: "checkmark.circle").foregroundStyle(.teal)
            case .denied:
                Label(t("フルディスクアクセスの確認が必要です", "Check Full Disk Access", "请检查完全磁盘访问权限"),
                      systemImage: "lock.fill").foregroundStyle(.orange)
            case .unknown:
                Label(t("フルディスクアクセスの判定不能", "Full Disk Access status unknown", "无法判断完全磁盘访问权限"),
                      systemImage: "questionmark.circle")
            }
            HStack {
                Button(t("フルディスクアクセス設定…", "Full Disk Access Settings…", "完全磁盘访问权限设置…")) {
                    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
                    failed = !NSWorkspace.shared.open(url)
                }
                Button(t("再確認", "Check again", "重新检查")) { model.checkAccess() }
            }
            if failed {
                Text(t("システム設定 → プライバシーとセキュリティ → フルディスクアクセス",
                       "System Settings → Privacy & Security → Full Disk Access",
                       "系统设置 → 隐私与安全性 → 完全磁盘访问权限")).textSelection(.enabled)
            }
        }
    }
}

struct AccessGuide: View {
    @ObservedObject var model: Model
    let tutorial: Bool
    @Environment(\.dismiss) private var dismiss

    private func t(_ ja: String, _ en: String, _ zh: String) -> String {
        model.t(ja, en, zh)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                if tutorial {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                } else {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(.teal)
                }
                Text(tutorial ? t("はじめての使い方", "Getting started", "快速入门")
                     : t("フルディスクアクセス", "Full Disk Access", "完全磁盘访问权限")).font(.title.bold())
                Spacer()
                Picker(t("言語", "Language", "语言"), selection: $model.language) {
                    Text("English").tag(AppLanguage.en)
                    Text("简体中文").tag(AppLanguage.zh)
                    Text("日本語").tag(AppLanguage.ja)
                }.labelsHidden().fixedSize()
            }
            if tutorial {
                step(1, t("候補の確認", "Review candidates", "查看候选项"),
                     t("「除外フォルダ」と「開発ツール」で候補を確認します。標準では主にキャッシュやログを提案します。",
                       "Review folder and developer tool suggestions. Standard focuses on caches and logs.",
                       "在“排除文件夹”和“开发工具”中查看候选项。标准模式主要推荐缓存和日志。"))
                step(2, t("除外登録", "Add exclusions", "添加排除项"),
                     t("選択したフォルダの中身は今後のバックアップから外れます。未同期のファイルも含むため、登録前に内容を確認してください。",
                       "Review your selection carefully. Future backups will omit everything inside selected folders, including unsynced files.",
                       "请仔细核对。今后的备份将排除所选文件夹内的所有内容，包括未同步的文件。"))
                step(3, t("除外解除", "Remove exclusions", "移除排除项"),
                     t("「登録済み除外」で個別に解除できます。存在しないパスは「不要な除外」で整理できます。ファイルは削除されません。",
                       "Use Fixed exclusions to remove entries or Cleanup for missing paths. Files stay on disk.",
                       "在“已登记的排除项”中移除记录，在“无效排除项”中清理不存在的路径。不会删除文件。"))
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    AccessControls(model: model)
                    Text(t("閲覧は許可なしでも可能です。除外の登録・解除にはフルディスクアクセスと管理者認証が必要です。",
                           "You can browse without granting access. Changes require Full Disk Access and administrator authorization.",
                           "无需授权即可浏览。添加或移除排除项需要完全磁盘访问权限和管理员认证。"))
                    Text(t("許可する場合は「＋」で TimeMachineSift を追加し、スイッチをオンにしてください。アプリを再起動してから操作をやり直してください。",
                           "To grant access, use + to add TimeMachineSift and turn it on. Restart the app and retry the operation.",
                           "如需授权，请点按“＋”添加并启用 TimeMachineSift。重新启动应用后再试。"))
                    Button(t("Finderでのアプリ表示", "Show app in Finder", "在访达中显示应用")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            HStack {
                Spacer()
                Button(tutorial ? t("開始", "Get started", "开始") : t("閉じる", "Close", "关闭")) {
                    if tutorial { UserDefaults.standard.set(true, forKey: "tutorialSeen") }
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 580)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(number)).font(.headline).foregroundStyle(.teal)
                .frame(width: 26, height: 26).background(.teal.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
