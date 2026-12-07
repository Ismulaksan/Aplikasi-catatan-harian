import SwiftUI
import SwiftData

@main
public struct DayNoteAIApp: App {
    @StateObject private var container = AppContainer()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            ThemeRootContainer()
                .environmentObject(container)
                .environmentObject(container.store)
                .environmentObject(container.assistant)
                .environmentObject(container.voice)
                .environmentObject(container.supabaseAuth)
                .modelContainer(container.modelContainer)
        }
    }
}

private struct ThemeRootContainer: View {
    @EnvironmentObject private var store: DayNoteStore
    @EnvironmentObject private var auth: SupabaseAuthService

    var body: some View {
        let mode = store.fetchPreferences().themeModeRaw
        Group {
            if auth.sessionState.canEnterApp {
                RootTabView()
            } else {
                AuthGateView()
            }
        }
        .preferredColorScheme(mode == "dark" ? .dark : (mode == "light" ? .light : nil))
        .task {
            await auth.restoreSession()
        }
    }
}
