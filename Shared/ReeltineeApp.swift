import SwiftUI

@main
struct ReeltineeApp: App {
    @StateObject private var model = AppModel()

    init() {
        // Reads Increase Contrast before the bars are themed.
        _ = ThemeStore.shared
        Appearance.apply()
        #if os(iOS)
        Cast.setUp()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
        }
    }
}
