import SwiftUI
import SwiftData
import DayNoteCore

/// Root Native iOS Tab Navigation (spec §4):
/// Tab 1: AI Assistant | Tab 2: My Day | Tab 3: Tasks | Tab 4: Calendar | Tab 5: Memory
public struct RootTabView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian

        TabView(selection: $app.selectedTab) {
            AssistantHomeView()
                .tabItem {
                    Label(id ? "AI Assistant" : "AI Assistant", systemImage: "sparkles")
                }
                .tag(RootTab.assistant)

            MyDayView()
                .tabItem {
                    Label(id ? "My Day" : "My Day", systemImage: "sun.max.fill")
                }
                .tag(RootTab.myDay)

            TasksView()
                .tabItem {
                    Label(id ? "Tasks" : "Tasks", systemImage: "checkmark.circle.fill")
                }
                .tag(RootTab.tasks)

            CalendarScreenView()
                .tabItem {
                    Label(id ? "Calendar" : "Calendar", systemImage: "calendar")
                }
                .tag(RootTab.calendar)

            MemoryHubView()
                .tabItem {
                    Label(id ? "Memory" : "Memory", systemImage: "brain.head.profile")
                }
                .tag(RootTab.memory)
        }
        .tint(DayNoteTheme.primary(scheme))
        .sheet(isPresented: $app.showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $app.showVoiceSheet) {
            VoiceConversationSheet()
        }
        .task {
            await app.bootstrap()
        }
        .onOpenURL { url in
            app.handleDeepLink(url)
        }
    }
}
