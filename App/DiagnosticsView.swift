import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var model: Model
    @State private var result: BackupDiagnostics?
    @State private var reading = false
    private func t(_ ja: String, _ en: String, _ zh: String) -> String { model.t(ja, en, zh) }

    private func phase(_ status: BackupDiagnostics.Status) -> String {
        if !status.running { return t("実行なし（成否は未確認）", "Idle · outcome unknown", "未运行，结果未确认") }
        switch status.phase {
        case "PreparingSourceVolumes": return t("バックアップの準備中", "Preparing volumes", "正在准备备份")
        case "MountingDiskImage": return t("保存先に接続中", "Connecting to destination", "正在连接目标")
        case "Copying": return t("コピー中", "Copying", "正在复制")
        default: return status.phase ?? t("実行中", "Running", "运行中")
        }
    }

    private func detail(_ finding: BackupDiagnostics.Finding) -> String {
        switch finding {
        case .cleanup(let n):
            if n == 0 { return t("未完了のバックアップを検出", "Incomplete backups detected", "发现未完成的备份") }
            return t("整理候補の中断分を検出（\(n)件）", "Interrupted backups flagged for cleanup (\(n))", "发现待清理的中断备份（\(n) 项）")
        case .timeout: return t("保存先の書き込み試験がタイムアウト", "Destination write test timed out", "目标写入测试超时")
        case .writeFailure: return t("保存先の書き込み試験に失敗", "Destination write test failed", "目标写入测试失败")
        case .cancelled: return t("キャンセルが終わらずバックアップ処理が終了", "Backup service exited after a cancellation timeout", "取消超时，备份服务已退出")
        case .writeRate(let rate): return t("単一ファイルの書き込み試験", "Single-file test", "单文件写入测试") + " · " + rate
        case .smallRate(let rate): return t("複数ファイルの書き込み試験", "Multi-file test", "多文件写入测试") + " · " + rate
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button(t("診断実行", "Run diagnostics", "运行诊断"), systemImage: "stethoscope") {
                        reading = true
                        Task {
                            result = await Task.detached(priority: .utility) { BackupDiagnostics.read() }.value
                            reading = false
                        }
                    }.buttonStyle(.borderedProminent).disabled(reading)
                    if reading { ProgressView().controlSize(.small) }
                    Spacer()
                    if let result { Text(result.checked, style: .time).foregroundStyle(.secondary) }
                }
                Text(t("このMacのTime Machineの状態と直近3時間の記録を読み取ります。過去の処理や他の保存先の記録も含みます。",
                       "Reads Time Machine status and three hours of events on this Mac. Earlier sessions and other destinations may appear.",
                       "读取本机时间机器状态及最近三小时的记录，包括以往任务和其他目标。")).foregroundStyle(.secondary)
                if let result {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            if let status = result.status {
                                Text(phase(status)).font(.title3.bold())
                                if status.running {
                                    if let percent = status.percent {
                                        ProgressView(value: percent, total: 100)
                                        Text(percent / 100, format: .percent.precision(.fractionLength(1)))
                                    } else { Text(t("進捗率は未算出です。", "Progress unavailable.", "进度尚未计算。")) }
                                    if let changed = status.changed {
                                        LabeledContent(t("状態変更時刻", "Status changed", "状态变化时间"),
                                                       value: changed.formatted(date: .abbreviated, time: .standard))
                                    }
                                }
                            } else { Text(t("状態を取得できません。", "Status unavailable.", "无法读取状态。")) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                    Text(t("確認できた記録", "Recent evidence", "最近记录")).font(.headline)
                    if let events = result.events, !events.isEmpty {
                        ForEach(events) { event in
                            HStack(alignment: .top, spacing: 16) {
                                Text(event.time).monospacedDigit().foregroundStyle(.secondary)
                                Text(detail(event.finding))
                            }
                        }
                        Divider()
                        if events.contains(where: { $0.finding == .timeout || $0.finding == .writeFailure }) {
                            Label(t("保存先の応答が遅い可能性があります。接続の安定性と保存先の負荷を確認してください。", "Check the connection and destination load for slow writes.", "写入可能较慢。请检查连接稳定性和目标负载。"), systemImage: "network")
                        }
                        if events.contains(where: { if case .cleanup = $0.finding { return true }; return false }) {
                            Label(t("中断分の整理で準備が長引くことがあります。手動で削除せず、接続を維持してください。", "Cleanup may extend preparation. Stay connected and avoid manual deletion.", "清理可能延长准备时间。请保持连接，避免手动删除。"), systemImage: "clock")
                        }
                    } else {
                        Text(t("診断に使える記録がありません。権限や記録の保存期間によっては取得できません。",
                               "No usable events. Access or log retention may limit results.", "无可用记录。权限或日志保留时间可能限制结果。"))
                    }
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
