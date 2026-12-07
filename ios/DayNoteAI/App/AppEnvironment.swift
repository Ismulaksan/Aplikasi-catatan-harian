import Foundation
import SwiftUI
import SwiftData
import DayNoteCore

/// Central dependency container injected across all 5 tabs and Settings.
@MainActor
public final class AppContainer: ObservableObject {
    public let modelContainer: ModelContainer
    public let store: DayNoteStore
    public let assistant: AssistantCoordinator
    public let voice: VoiceAssistantService
    public let calendarService: CalendarService
    public let notificationService: NotificationService
    public let syncEngine: SyncEngine
    public let integrationManager: ExternalIntegrationManager
    public let keychain: KeychainService
    public let supabaseAuth: SupabaseAuthService
    public let backendClient: BackendAPIClient

    @Published public var selectedTab: RootTab = .assistant
    @Published public var showSettings: Bool = false
    @Published public var showQuickNoteSheet: Bool = false
    @Published public var showVoiceSheet: Bool = false

    public init(inMemory: Bool = false) {
        let container: ModelContainer
        do {
            container = try DayNoteStore.makeSharedModelContainer(inMemory: inMemory)
        } catch {
            // Safe fallback to in-memory container if persistent container cannot be opened
            container = try! DayNoteStore.makeSharedModelContainer(inMemory: true)
        }
        self.modelContainer = container
        let store = DayNoteStore(modelContext: container.mainContext)
        self.store = store
        self.assistant = AssistantCoordinator()
        self.voice = VoiceAssistantService()
        self.calendarService = CalendarService()
        self.notificationService = NotificationService()
        self.syncEngine = SyncEngine()
        self.integrationManager = ExternalIntegrationManager()
        let keychain = KeychainService()
        self.keychain = keychain
        self.supabaseAuth = SupabaseAuthService(keychain: keychain)
        self.backendClient = BackendAPIClient(keychain: keychain) {
            UserDefaults.standard.string(forKey: "daynote.backend.base_url") ?? ""
        }
    }

    public func bootstrap() async {
        await supabaseAuth.restoreSession()
        await notificationService.refreshStatus()
        await calendarService.fetchExternalEvents(around: Date())
        integrationManager.refreshStatuses(store: store, calendarService: calendarService)
        let prefs = store.fetchPreferences()
        voice.checkLocaleSupport(for: prefs.defaultLanguage)
        if !prefs.backendBaseURLString.isEmpty {
            UserDefaults.standard.set(prefs.backendBaseURLString, forKey: "daynote.backend.base_url")
        }
    }

    public func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "daynote" else { return }
        switch url.host?.lowercased() {
        case "assistant":
            selectedTab = .assistant
        case "voice":
            selectedTab = .assistant
            showVoiceSheet = true
        case "quick-note":
            selectedTab = .memory
            showQuickNoteSheet = true
        case "tasks":
            selectedTab = .tasks
        case "myday":
            selectedTab = .myDay
        case "calendar":
            selectedTab = .calendar
        default:
            break
        }
    }
}

public enum RootTab: Int, Hashable, CaseIterable {
    case assistant = 0
    case myDay = 1
    case tasks = 2
    case calendar = 3
    case memory = 4
}
