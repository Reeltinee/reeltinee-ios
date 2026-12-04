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
            #if os(iOS) && DEBUG
            if let variant = PlayerControlsPreview.variant {
                // The UI tests' player controls with canned values (PhonePlayer.swift).
                PlayerControlsPreview(variant: variant)
                    .font(.ui())
                    .preferredColorScheme(.dark)
            } else {
                RootView()
                    .environmentObject(model)
            }
            #else
            RootView()
                .environmentObject(model)
            #endif
        }
    }
}
