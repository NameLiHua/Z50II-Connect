import SwiftUI
import AppCore

@main
struct Z50IIConnectApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(model.settings.darkTheme ? .dark : .light)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { model.onAppForeground() }
                }
        }
    }
}