import SwiftUI
import AppCore

struct LiveScreen: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ConnectionSummaryBar()
                    PlaceholderCard(
                        icon: "camera.aperture",
                        title: "即拍",
                        text: "实时取景预览、半按/全按快门与拍后回看将在 M6 阶段实现；当前里程碑先跑通连接、浏览与传输。"
                    )
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("即拍")
        }
    }
}

// LockedScreen 已在 M5 实现，见 LockedScreen.swift。