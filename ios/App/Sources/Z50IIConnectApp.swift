import SwiftUI
import AppCore

@main
struct Z50IIConnectApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(model.settings.darkTheme ? .dark : .light)
        }
    }
}