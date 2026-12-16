import SwiftUI
import ServiceManagement

struct HelperSettings: View {
    @ObservedObject var model: Model
    @State private var status = HelperClient.service.status
    @State private var error = ""
    @State private var working = false
    private func t(_ ja: String, _ en: String, _ zh: String) -> String { model.t(ja, en, zh) }

    var body: some View {
        Section(t("管理者ヘルパー", "Privileged helper", "管理员辅助程序")) {
            if !HelperClient.signed {
                Label(t("プレビュー版・読み取り専用", "Preview · Read only", "预览版 · 只读"), systemImage: "eye")
                Text(t("除外の変更には Developer ID で署名・公証された版が必要です。",
                       "Changes require a notarized Developer ID build.",
                       "更改排除项需要经过 Developer ID 签名和公证的版本。"))
            } else {
                Text(t("本人のホーム内の固定除外だけを変更します。登録には macOS の管理者承認が必要です。",
                       "Only fixed exclusions in your home can be changed. Registration requires macOS administrator approval.",
                       "仅更改当前用户主目录内的固定排除项。注册需要 macOS 管理员批准。"))
                switch status {
                case .enabled:
                    Label(t("登録済み", "Registered", "已注册"), systemImage: "checkmark.circle")
                case .requiresApproval:
                    Button(t("ログイン項目での承認…", "Review in Login Items…", "在登录项中批准…")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                default:
                    Button(t("ヘルパー登録…", "Register helper…", "注册辅助程序…")) {
                        do { try HelperClient.service.register(); error = "" }
                        catch { self.error = error.localizedDescription }
                        status = HelperClient.service.status
                        model.helperReady = HelperClient.ready
                    }
                }
                if status == .enabled || status == .requiresApproval {
                    Button(t("ヘルパー登録解除", "Unregister helper", "注销辅助程序")) {
                        working = true
                        Task {
                            defer { working = false; status = HelperClient.service.status; model.helperReady = HelperClient.ready }
                            do { try await HelperClient.service.unregister(); error = "" }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
            }
        }.disabled(working)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = HelperClient.service.status
            model.helperReady = HelperClient.ready
        }
    }
}
