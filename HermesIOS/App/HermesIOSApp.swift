import SwiftUI

@main
struct HermesIOSApp: App {
    @State private var settings = AppSettings()
    @State private var store = HermesStore()
    @State private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(store)
                .environment(router)
                .tint(settings.accent.fill)
                .preferredColorScheme(settings.colorScheme.colorScheme)
                .onOpenURL { router.open($0) }
        }
    }
}

extension AppSettings.ColorSchemePreference {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
