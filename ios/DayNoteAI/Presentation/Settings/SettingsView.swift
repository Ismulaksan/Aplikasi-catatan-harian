import SwiftUI
import DayNoteCore

/// Complete Settings Screen (spec §4, §8.1, §16, §19, §20, §26):
/// Account, AI Configuration, Balanced Autonomy, Language, Privacy, Notifications,
/// Siri & Voice, Integrations, Data Management (Export & Delete All), Backup & Sync,
/// and clearly labeled Preview/Testing Sample Data Seeder.
public struct SettingsView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @EnvironmentObject private var auth: SupabaseAuthService
    @Environment(\.dismiss) private var dismiss

    @State private var themeMode: String = "system"
    @State private var personality: PersonalityMode = .adaptive
    @State private var languagePref: LanguagePreference = .automatic
    @State private var defaultLang: AppLanguage = .indonesian
    @State private var routingMode: PreferredRoutingMode = .hybridAuto
    @State private var cloudConsented: Bool = false
    @State private var cloudSyncEnabled: Bool = false
    @State private var backendURL: String = ""
    @State private var voiceEnabled: Bool = true
    @State private var voiceAutoSpeak: Bool = true
    @State private var voiceRate: Double = 0.5
    @State private var autoLowRisk: Bool = true
    @State private var confirmMediumRisk: Bool = true
    @State private var autoMemoryWrites: Bool = false
    @State private var morningBriefing: Bool = true
    @State private var deadlineAlerts: Bool = true
    @State private var taskReminders: Bool = true
    @State private var eveningReview: Bool = true
    @State private var weeklySummary: Bool = true
    @State private var smartSuggestions: Bool = true

    @State private var signInEmail: String = ""
    @State private var statusBanner: String? = nil
    @State private var showDeleteConfirm = false
    @State private var exportedJSONPreview: String? = nil

    private let foundationModels = FoundationModelsClient()

    public init() {}

    public var body: some View {
        let onDeviceStatus = foundationModels.availabilityStatus()
        let integrations = store.fetchIntegrations()

        NavigationStack {
            Form {
                if let statusBanner {
                    Section {
                        Text(statusBanner).font(DayNoteTypography.caption).foregroundStyle(Color.purple)
                    }
                }

                // 1. Account, Supabase Auth & Cloud Backend
                Section("Account, Supabase Auth & Protected Routes") {
                    LabeledContent("Session State", value: sessionLabel)
                    LabeledContent("User ID", value: String(store.userID.uuidString.prefix(8)) + "…")
                    Button(auth.sessionState.isAuthorizedForProtectedCloudRoutes ? "Sign Out & Lock Protected Routes" : "Open Supabase Sign-In Gate", role: auth.sessionState.isAuthorizedForProtectedCloudRoutes ? .destructive : nil) {
                        Task {
                            await auth.signOut()
                            dismiss()
                        }
                    }
                    TextField("Backend HTTPS URL (e.g. https://api.daynote.ai)", text: $backendURL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    TextField("Account Email (for backend JWT sign-in)", text: $signInEmail)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                    HStack {
                        Button("Sign In to Backend") {
                            Task { await performSignIn() }
                        }
                        .disabled(backendURL.trimmed.isEmpty || signInEmail.trimmed.isEmpty)
                        Spacer()
                        if app.backendClient.isConfiguredAndAuthenticated {
                            Button("Sign Out", role: .destructive) {
                                Task {
                                    await app.backendClient.signOut()
                                    statusBanner = "Signed out; Keychain tokens cleared."
                                }
                            }
                        }
                    }
                }

                // 2. AI Configuration & Hybrid Model Router
                Section("AI Configuration") {
                    Picker("Personality Mode", selection: $personality) {
                        ForEach(PersonalityMode.allCases, id: \.self) { m in Text(m.title(defaultLang)).tag(m) }
                    }
                    Picker("AI Processing Route", selection: $routingMode) {
                        Text("Hybrid Auto (Recommended)").tag(PreferredRoutingMode.hybridAuto)
                        Text("Local-Only (Strict Privacy)").tag(PreferredRoutingMode.localOnly)
                        Text("Cloud Preferred").tag(PreferredRoutingMode.cloudPreferred)
                    }
                    LabeledContent("On-Device Model", value: onDeviceStatus.statusDescription)
                    Picker("Appearance Theme", selection: $themeMode) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                }

                // 3. Balanced Autonomy Rules
                Section("Balanced Autonomy & Safety") {
                    Toggle("Auto-run Low-Risk Actions (notes, tasks, drafts)", isOn: $autoLowRisk)
                    Toggle("Confirm Medium-Risk Actions (reschedule, bulk edit)", isOn: $confirmMediumRisk)
                    Toggle("Auto-save Explicit Non-Sensitive Memories", isOn: $autoMemoryWrites)
                    LabeledContent("High-Risk Actions", value: "Always Requires Approval (Locked)")
                        .foregroundStyle(.secondary)
                }

                // 4. Adaptive Language
                Section("Language") {
                    Picker("Language Mode", selection: $languagePref) {
                        Text("Adaptive (Follow User)").tag(LanguagePreference.automatic)
                        Text("Bahasa Indonesia").tag(LanguagePreference.indonesian)
                        Text("English").tag(LanguagePreference.english)
                    }
                    Picker("Default Language", selection: $defaultLang) {
                        ForEach(AppLanguage.allCases, id: \.self) { l in Text(l.displayName).tag(l) }
                    }
                }

                // 5. Privacy & Consent
                Section("Privacy & Security") {
                    Toggle("Allow Cloud AI Processing (Non-Sensitive Only)", isOn: $cloudConsented)
                    Text("Sensitive personal facts, passwords, IDs, and financial numbers are kept strictly on-device and never transmitted to cloud AI.")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                // 6. Notifications
                Section("Notifications & Proactive Assistant") {
                    Toggle("Morning Briefing", isOn: $morningBriefing)
                    Toggle("Deadline Alerts", isOn: $deadlineAlerts)
                    Toggle("Task Reminders", isOn: $taskReminders)
                    Toggle("Evening Review", isOn: $eveningReview)
                    Toggle("Weekly Summary", isOn: $weeklySummary)
                    Toggle("Smart Suggestions", isOn: $smartSuggestions)
                    Button("Request Permission & Reconcile (\(app.notificationService.scheduledCount)/\(NotificationService.maxScheduledBudget))") {
                        Task {
                            saveChanges()
                            let granted = await app.notificationService.requestAuthorization()
                            if granted {
                                await app.notificationService.reconcileNotifications(
                                    reminders: store.fetchReminders(),
                                    tasks: store.fetchTasks(),
                                    preferences: store.fetchNotificationPreference(),
                                    language: defaultLang
                                )
                                statusBanner = "Notifications reconciled (\(app.notificationService.scheduledCount) scheduled)."
                            } else {
                                statusBanner = "Notification permission denied in iOS Settings."
                            }
                        }
                    }
                }

                // 7. Siri & Voice
                Section("Siri & Voice Assistant") {
                    Toggle("Voice Assistant Enabled", isOn: $voiceEnabled)
                    Toggle("Speak AI Responses Automatically", isOn: $voiceAutoSpeak)
                    VStack(alignment: .leading) {
                        Text("Speaking Speed: \(String(format: "%.2fx", voiceRate * 2.0))").font(DayNoteTypography.caption)
                        Slider(value: $voiceRate, in: 0.3 ... 0.65)
                    }
                    LabeledContent("Speech Locale Check", value: "\(app.voice.activeLocaleIdentifier) (\(app.voice.isLocaleSupportedOnDevice ? "Supported" : "Unavailable"))")
                    Text("Tip: Say \"Hey Siri, Create Task in DayNote\" or assign Open DayNote AI to your iPhone Action Button.")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                // 8. Modular External Integrations
                Section("Integrations") {
                    ForEach(integrations, id: \.id) { conn in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(conn.provider.displayName, systemImage: conn.provider.iconName)
                                    .font(DayNoteTypography.cardTitle)
                                Spacer()
                                Text(conn.status.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(conn.status == .connected ? DayNoteTheme.lowColor : .secondary)
                            }
                            Text(conn.lastError ?? conn.provider.requiredExternalSetupNote)
                                .font(.caption2).foregroundStyle(.secondary)
                            HStack {
                                if conn.status == .connected {
                                    Button("Disconnect", role: .destructive) {
                                        app.integrationManager.disconnect(provider: conn.provider, store: store)
                                    }
                                    .font(.caption2).buttonStyle(.bordered)
                                } else {
                                    Button("Connect") {
                                        Task {
                                            await app.integrationManager.connect(provider: conn.provider, store: store, calendarService: app.calendarService)
                                            statusBanner = app.integrationManager.lastStatusMessage
                                        }
                                    }
                                    .font(.caption2).buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }

                // 9. Backup, Synchronization & Data Management
                Section("Backup, Sync & Data Management") {
                    Toggle("Enable Cloud Sync", isOn: $cloudSyncEnabled)
                    LabeledContent("Sync Status", value: app.syncEngine.state.statusLabel)
                    Button("Sync Queued Operations Now (\(app.syncEngine.pendingOperations.count))") {
                        Task {
                            saveChanges()
                            await app.syncEngine.syncNow(using: app.backendClient, isCloudSyncEnabled: cloudSyncEnabled)
                            statusBanner = "Sync status: \(app.syncEngine.state.statusLabel)"
                        }
                    }

                    Button("Export Personal Data (JSON)") {
                        if let data = try? store.exportAllUserDataJSON(), let str = String(data: data, encoding: .utf8) {
                            exportedJSONPreview = str
                        }
                    }

                    Button("Load Labeled Preview / Test Sample Data") {
                        store.seedLabeledPreviewData()
                        statusBanner = "Loaded labeled [Sample] records for preview & testing."
                    }

                    Button("Delete All Local Account Data", role: .destructive) {
                        showDeleteConfirm = true
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save & Done") {
                        saveChanges()
                        dismiss()
                    }
                }
            }
            .onAppear { loadCurrentValues() }
            .alert("Permanently Delete All Data?", isPresented: $showDeleteConfirm) {
                Button("Delete Everything", role: .destructive) {
                    store.deleteAllUserData()
                    app.keychain.clearAll()
                    statusBanner = "All local data and Keychain credentials permanently deleted."
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes all tasks, notes, memories, documents, journals, and search indexes on this device.")
            }
            .sheet(item: Binding(get: { exportedJSONPreview.map { ExportPreview(text: $0) } }, set: { _ in exportedJSONPreview = nil })) { preview in
                NavigationStack {
                    ScrollView {
                        Text(preview.text)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding()
                    }
                    .navigationTitle("Data Export (JSON)")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { exportedJSONPreview = nil } } }
                }
            }
        }
    }

    private struct ExportPreview: Identifiable { let id = UUID(); let text: String }

    private var sessionLabel: String {
        switch auth.sessionState {
        case .authenticated(let u): "Supabase Verified (\(u.email))"
        case .localOfflineGuest: "Local-Only Offline Mode"
        case .unauthenticated: "Locked (Sign In Required)"
        }
    }

    private func loadCurrentValues() {
        let p = store.fetchPreferences()
        let a = store.fetchAutonomyRule()
        let n = store.fetchNotificationPreference()
        themeMode = p.themeModeRaw
        personality = p.personalityMode
        languagePref = p.languagePreference
        defaultLang = p.defaultLanguage
        routingMode = p.routingMode
        cloudConsented = p.cloudAIProcessingConsented
        cloudSyncEnabled = p.cloudSyncEnabled
        backendURL = p.backendBaseURLString
        voiceEnabled = p.voiceEnabled
        voiceAutoSpeak = p.voiceAutoSpeakReplies
        voiceRate = p.voiceSpeakingRate
        autoLowRisk = a.autoExecuteLowRisk
        confirmMediumRisk = a.confirmMediumRisk
        autoMemoryWrites = a.autoExecuteAuthorizedMemoryWrites
        morningBriefing = n.morningBriefingEnabled
        deadlineAlerts = n.deadlineAlertsEnabled
        taskReminders = n.taskRemindersEnabled
        eveningReview = n.eveningReviewEnabled
        weeklySummary = n.weeklySummaryEnabled
        smartSuggestions = n.smartSuggestionsEnabled
        signInEmail = store.currentUser.email ?? ""
    }

    private func saveChanges() {
        let p = store.fetchPreferences()
        p.themeModeRaw = themeMode
        p.personalityMode = personality
        p.languagePreference = languagePref
        p.defaultLanguage = defaultLang
        p.routingMode = routingMode
        p.cloudAIProcessingConsented = cloudConsented
        p.cloudSyncEnabled = cloudSyncEnabled
        p.backendBaseURLString = backendURL.trimmed
        p.voiceEnabled = voiceEnabled
        p.voiceAutoSpeakReplies = voiceAutoSpeak
        p.voiceSpeakingRate = voiceRate
        UserDefaults.standard.set(p.backendBaseURLString, forKey: "daynote.backend.base_url")

        let a = store.fetchAutonomyRule()
        a.autoExecuteLowRisk = autoLowRisk
        a.confirmMediumRisk = confirmMediumRisk
        a.autoExecuteAuthorizedMemoryWrites = autoMemoryWrites

        let n = store.fetchNotificationPreference()
        n.morningBriefingEnabled = morningBriefing
        n.deadlineAlertsEnabled = deadlineAlerts
        n.taskRemindersEnabled = taskReminders
        n.eveningReviewEnabled = eveningReview
        n.weeklySummaryEnabled = weeklySummary
        n.smartSuggestionsEnabled = smartSuggestions

        store.save()
        app.voice.checkLocaleSupport(for: defaultLang)
    }

    private func performSignIn() async {
        saveChanges()
        do {
            let resp = try await app.backendClient.signIn(email: signInEmail.trimmed, displayName: store.fetchProfile().fullName)
            store.currentUser.email = signInEmail.trimmed
            store.currentUser.isLocalGuest = false
            store.save()
            statusBanner = "Signed in as \(signInEmail) (session stored in Keychain, user \(resp.userID.uuidString.prefix(8))…)."
        } catch {
            statusBanner = "Sign-in failed: \(error.localizedDescription)"
        }
    }
}
