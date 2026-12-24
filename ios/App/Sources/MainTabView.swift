import SwiftUI
import PTPCore
import AppCore

struct MainTabView: View {
    var body: some View {
        TabView {
            LiveScreen()
                .tabItem { Label("即拍", systemImage: "camera.aperture") }
            LibraryScreen()
                .tabItem { Label("浏览", systemImage: "photo.on.rectangle") }
            LockedScreen()
                .tabItem { Label("锁定", systemImage: "lock") }
            SettingsScreen()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}

/// Connection status card shown at the top of every tab. Also surfaces the reconnect banner,
/// mirroring Android where Reconnecting stays on the main scaffold instead of the connect screen.
struct ConnectionSummaryBar: View {
    @EnvironmentObject var model: AppModel

    @ViewBuilder var body: some View {
        if case .reconnecting(let attempt, let delay, let error, _, _) = model.connectionState {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView()
                    Text(delay > 0 ? "连接中断，\(delay / 1000) 秒后第 \(attempt) 次自动重连" : "正在自动重连（第 \(attempt) 次尝试）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.orange)
                }
                Text("上次中断原因：\(error)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                HStack {
                    Button("立即重试") { model.connection.nudgeReconnect() }
                        .font(.system(size: 12))
                    Button("取消重连") { model.connection.disconnect() }
                        .font(.system(size: 12))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)
        } else if case .connected(let info) = model.connectionState {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    Text("\(info.cameraName) · \(info.host)")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                let cards = model.storageInfos.filter { !$0.isSdram }
                Text(storageText(cards))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)
        }
    }

    private func storageText(_ cards: [PtpStorageInfo]) -> String {
        if cards.isEmpty { return "未读取到存储卡信息" }
        return cards.map { s in
            String(format: "%@ 剩余 %.1fGB / %.1fGB",
                   s.volumeLabel,
                   Double(s.freeSpace) / 1_073_741_824.0,
                   Double(s.maxCapacity) / 1_073_741_824.0)
        }.joined(separator: " · ")
    }
}