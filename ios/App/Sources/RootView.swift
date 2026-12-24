import SwiftUI
import AppCore

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch model.connectionState {
            case .disconnected, .failed, .preparing:
                ConnectView()
            default:
                MainTabView()
            }
        }
        .onAppear {
            model.autoConnectOnLaunchIfNeeded()
        }
    }
}