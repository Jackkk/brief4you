import SwiftUI

@main
struct Brief4youApp: App {
    @State private var model = AppModel()

    init() {
        #if DEBUG
        // For testing with a local server: run with the launch argument `-apiBaseURL http://127.0.0.1:8765`.
        // Saved in the App Group so the share extension uses the same server.
        AppGroup.defaults.set(UserDefaults.standard.string(forKey: "apiBaseURL"), forKey: "apiBaseURL")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { url in
                    model.handleDeepLink(url)
                }
        }
    }
}
