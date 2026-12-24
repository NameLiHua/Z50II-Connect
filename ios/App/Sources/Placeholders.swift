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

struct LibraryScreen: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ConnectionSummaryBar()
                    PlaceholderCard(
                        icon: "photo.on.rectangle",
                        title: "浏览与传输",
                        text: "缩略图浏览、原图/视频入队、断点续传与校验将在 M3–M4 阶段实现；原图会保存到「文件 → 我的 iPhone → Z50II Connect」。"
                    )
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("浏览")
        }
    }
}

struct LockedScreen: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ConnectionSummaryBar()
                    PlaceholderCard(
                        icon: "lock",
                        title: "锁定照片",
                        text: "锁定标记照片的自动拉取（含基线初始化与已导入记录）将在 M5 阶段实现。"
                    )
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("锁定")
        }
    }
}