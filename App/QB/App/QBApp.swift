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
                // QBB2-20: Settings opens as a real full-screen page (never part-way, never resized by scrolling).
                // It hangs outside the language .id so switching the language rebuilds the app under it while it
                // stays open; its own content is rebuilt for the new language.
                .fullScreenCover(isPresented: $app.showSettings) {
                    SettingsScreen()
                        .environmentObject(app)
                        .environmentObject(app.library)
                        .environmentObject(app.searchMemory)
                        .environment(\.layoutDirection, app.language.direction)
                        .environment(\.locale, app.language.locale)
                        .preferredColorScheme(.dark)
                        .tint(.white)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .id(app.language)
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Portrait everywhere; the player (phase 2) unlocks landscape while it is open.
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    /// QBB2-27 (item 68): Trakt syncs by itself whenever the app comes to the front (only once he connected it).
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated { TraktStore.shared.start() }
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}
