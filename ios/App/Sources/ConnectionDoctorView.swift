import SwiftUI
import UIKit
import AppCore

struct ConnectionDoctorView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var checks: [DoctorCheck] = []
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                statusBadge(check.status)
                                Text(check.title).font(.system(size: 14, weight: .semibold))
                            }
                            Text(check.detail)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("系统检查（只读，不会修改任何设置）")
                }

                Section("快捷入口") {
                    Button("打开本应用设置") { openAppSettings() }
                    Button(copied ? "已复制诊断摘要" : "复制诊断摘要") { copySummary() }
                }
            }
            .navigationTitle("连接医生")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("重新检查") { refresh() }
                }
            }
            .onAppear { refresh() }
        }
    }

    private func refresh() {
        checks = ConnectionDoctorCore.inspect(
            interfaces: NetworkUtils.localIPv4Interfaces(),
            stateSummary: model.connection.stateSummary()
        )
    }

    private func copySummary() {
        let extra = model.log.readTail(maxLines: 80)
        UIPasteboard.general.string = ConnectionDoctorCore.summary(checks: checks, extra: extra)
        copied = true
    }

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @ViewBuilder private func statusBadge(_ status: CheckStatus) -> some View {
        switch status {
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
        case .warn:
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
        case .info:
            Image(systemName: "info.circle.fill").foregroundColor(.blue)
        }
    }
}