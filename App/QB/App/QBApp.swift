import SwiftUI

@main
struct QBApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.library)
                .environmentObject(app.searchMemory)
                .environment(\.layoutDirection, app.language.direction)
                .environment(\.locale, app.language.locale)
                .preferredColorScheme(.dark)
                .tint(.white)
                // QBB2-15: reading text grows with the phone's text size, never past this (buttons stay fixed).
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .id(app.language)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Portrait everywhere; the player (phase 2) unlocks landscape while it is open.
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}
