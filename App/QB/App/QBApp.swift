import SwiftUI

@main
struct QBApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState()
    /// QBB2-24: a profile switch rebuilds the app under the new profile at once (like a language switch).
    @ObservedObject private var profile = ProfileIdentity.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(profile.id)
                .environmentObject(app)
                .environmentObject(app.library)
                .environmentObject(app.searchMemory)
                .environment(\.layoutDirection, app.language.direction)
                .environment(\.locale, app.language.locale)
                .preferredColorScheme(.dark)
                // Redesign: the user's accent colour tints the system controls, live (Appearance.swift).
                .appAppearance()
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
                        .appAppearance()
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .id(app.language)
                        // QBB2-21: a see-through cover, so while the page follows a swipe down the app shows behind
                        // it (the page paints its own solid background at rest).
                        .presentationBackground(.clear)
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
