import SwiftUI
import SwiftData
import DayNoteCore

/// TAB 1 – AI ASSISTANT (spec §4 & §22.1)
/// Contains: Branding, Time-of-day Greeting, Interactive AI Orb (5 states), AI Status,
/// Quick Commands, Action Center (Balanced Autonomy approvals), Chat Thread, Voice Button,
/// Conversation History, Research/Writing Studio launcher, and Settings access.
public struct AssistantHomeView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @EnvironmentObject private var assistant: AssistantCoordinator
    @EnvironmentObject private var voice: VoiceAssistantService
    @Environment(\.colorScheme) private var scheme

    @State private var inputText: String = ""
    @State private var showHistorySheet = false
    @State private var showStudioSheet = false
    @State private var showActionLogsSheet = false

    private let personalityEngine = PersonalityEngine()

    public init() {}

    public var body: some View {
        let prefs = store.fetchPreferences()
        let profile = store.fetchProfile()
        let lang = prefs.defaultLanguage
        let id = lang == .indonesian
        let messages = (assistant.activeConversation?.messages ?? []).sorted { $0.createdAt < $1.createdAt }
        let displayName = profile.fullName.trimmed.isEmpty ? store.currentUser.displayName : profile.fullName

        NavigationStack {
            ZStack {
                DayNoteTheme.background(scheme).ignoresSafeArea()

                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 16) {
                                // Hero Orb & Greeting Header
                                heroHeader(greeting: personalityEngine.timeOfDayGreeting(for: Date(), language: lang, name: displayName), lang: lang, prefs: prefs)

                                // Pending Balanced Autonomy Confirmations (AI Action Center)
                                if !assistant.pendingApprovals.isEmpty {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Label(id ? "Menunggu Persetujuan Anda" : "Awaiting Your Approval", systemImage: "shield.lefthalf.filled")
                                            .font(DayNoteTypography.cardTitle)
                                            .foregroundStyle(DayNoteTheme.warningColor)

                                        ForEach(assistant.pendingApprovals) { proposal in
                                            ActionApprovalCard(proposal: proposal, language: lang) {
                                                Task {
                                                    await assistant.approvePendingAction(
                                                        proposal,
                                                        store: store,
                                                        calendarService: app.calendarService,
                                                        notificationService: app.notificationService,
                                                        syncEngine: app.syncEngine
                                                    )
                                                    DayNoteHaptics.success(enabled: prefs.hapticsEnabled)
                                                }
                                            } onReject: {
                                                assistant.rejectPendingAction(proposal, store: store)
                                            }
                                        }
                                    }
                                    .padding(.horizontal)
                                }

                                // Quick Action Suggestions when starting a conversation
                                if messages.isEmpty {
                                    quickCommandsSection(lang: lang)
                                        .padding(.horizontal)
                                }

                                // Conversation Thread
                                LazyVStack(spacing: 12) {
                                    ForEach(messages, id: \.id) { msg in
                                        MessageBubbleView(message: msg)
                                            .id(msg.id)
                                    }
                                }
                                .padding(.horizontal)
                                .padding(.bottom, 16)
                            }
                            .padding(.top, 8)
                        }
                        .onChange(of: messages.count) { _, _ in
                            if let lastID = messages.last?.id {
                                withAnimation { proxy.scrollTo(lastID, anchor: .bottom) }
                            }
                        }
                    }

                    // Bottom Composer + Floating Voice Input
                    composerBar(lang: lang, haptics: prefs.hapticsEnabled)
                }
            }
            .navigationTitle("DAYNOTE AI")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button { showStudioSheet = true } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .accessibilityLabel(id ? "Studio Riset & Penulisan" : "Research & Writing Studio")

                    Button { showActionLogsSheet = true } label: {
                        Image(systemName: "bolt.shield")
                    }
                    .accessibilityLabel(id ? "Log Tindakan AI" : "AI Action Center Log")

                    Button { showHistorySheet = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel(id ? "Riwayat Percakapan" : "Conversation History")

                    Button { app.showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showHistorySheet) {
                ConversationHistorySheet()
            }
            .sheet(isPresented: $showStudioSheet) {
                ResearchWritingStudioView()
            }
            .sheet(isPresented: $showActionLogsSheet) {
                AIActionCenterLogSheet()
            }
        }
    }

    @ViewBuilder
    private func heroHeader(greeting: String, lang: AppLanguage, prefs: UserPreference) -> some View {
        DayNoteCard {
            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(greeting)
                            .font(DayNoteTypography.sectionTitle)
                            .foregroundStyle(DayNoteTheme.primaryText(scheme))
                        Text("Your Adaptive Personal AI Assistant")
                            .font(DayNoteTypography.caption)
                            .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                    }
                    Spacer()
                    StatusBadge(
                        text: app.syncEngine.isOnline ? "Online" : "Offline",
                        systemImage: app.syncEngine.isOnline ? "wifi" : "wifi.slash",
                        tint: app.syncEngine.isOnline ? DayNoteTheme.lowColor : DayNoteTheme.warningColor
                    )
                }

                AIOrbView(state: assistant.orbState, audioLevel: voice.audioLevel, size: 88) {
                    DayNoteHaptics.impact(.medium, enabled: prefs.hapticsEnabled)
                    app.showVoiceSheet = true
                }

                Text(assistant.orbState.statusLabel(lang))
                    .font(DayNoteTypography.caption)
                    .foregroundStyle(DayNoteTheme.primary(scheme))

                HStack(spacing: 8) {
                    StatusBadge(
                        text: prefs.personalityMode.title(lang),
                        systemImage: "slider.horizontal.3",
                        tint: DayNoteTheme.primary(scheme)
                    )
                    StatusBadge(
                        text: lang.displayName,
                        systemImage: "globe",
                        tint: DayNoteTheme.secondary(scheme)
                    )
                }

                if !assistant.lastRoutingSummary.isEmpty {
                    Text(assistant.lastRoutingSummary)
                        .font(.caption2)
                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func quickCommandsSection(lang: AppLanguage) -> some View {
        let id = lang == .indonesian
        let commands: [(String, String)] = id ? [
            ("Atur pekerjaan besok", "Tolong atur pekerjaan saya untuk besok"),
            ("Tugas belum selesai", "Apa pekerjaan yang belum selesai?"),
            ("Analisis prioritas", "Analisis pekerjaan apa yang paling membutuhkan perhatian"),
            ("Ringkas minggu ini", "Ringkas seluruh aktivitas minggu ini"),
            ("Cari catatan rapat", "Carikan catatan tentang rapat sebelumnya"),
            ("Ingat preferensi", "Ingat bahwa jam fokus saya pukul 09.00 sampai 12.00"),
        ] : [
            ("Plan tomorrow", "Plan my tasks and schedule for tomorrow"),
            ("Unfinished tasks", "What tasks are still pending?"),
            ("Prioritize work", "Analyze which tasks need the most attention"),
            ("Weekly summary", "Summarize all my activities this week"),
            ("Search meeting notes", "Find my notes about previous meetings"),
            ("Remember preference", "Remember that my deep focus hours are 9 AM to 12 PM"),
        ]

        VStack(alignment: .leading, spacing: 10) {
            Text(id ? "Perintah Cepat" : "Quick Commands")
                .font(DayNoteTypography.cardTitle)
                .foregroundStyle(DayNoteTheme.primaryText(scheme))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(commands, id: \.0) { title, prompt in
                    Button {
                        submit(prompt)
                    } label: {
                        HStack {
                            Text(title)
                                .font(DayNoteTypography.caption)
                                .foregroundStyle(DayNoteTheme.primaryText(scheme))
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2)
                                .foregroundStyle(DayNoteTheme.primary(scheme))
                        }
                        .padding(12)
                        .background(DayNoteTheme.surface(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DayNoteTheme.border(scheme)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func composerBar(lang: AppLanguage, haptics: Bool) -> some View {
        let id = lang == .indonesian
        HStack(spacing: 10) {
            Button {
                DayNoteHaptics.impact(.medium, enabled: haptics)
                app.showVoiceSheet = true
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(DayNoteTheme.aiGradient(scheme), in: Circle())
            }
            .accessibilityLabel(id ? "Asisten Suara" : "Voice Assistant")

            TextField(id ? "Tanya atau beri perintah ke DayNote AI..." : "Ask or instruct DayNote AI...", text: $inputText, axis: .vertical)
                .lineLimit(1 ... 4)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(DayNoteTheme.surface(scheme), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(DayNoteTheme.border(scheme)))

            Button {
                DayNoteHaptics.impact(.light, enabled: haptics)
                submit(inputText)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(inputText.trimmed.isEmpty ? DayNoteTheme.secondaryText(scheme) : DayNoteTheme.primary(scheme))
            }
            .disabled(inputText.trimmed.isEmpty)
            .accessibilityLabel(id ? "Kirim pesan" : "Send message")
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(DayNoteTheme.background(scheme).opacity(0.95))
    }

    private func submit(_ text: String) {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { return }
        inputText = ""
        Task {
            _ = await assistant.sendMessage(
                trimmed,
                store: store,
                calendarService: app.calendarService,
                notificationService: app.notificationService,
                syncEngine: app.syncEngine,
                backendClient: app.backendClient
            )
        }
    }
}

// MARK: - Supporting Assistant Views

public struct MessageBubbleView: View {
    public let message: MessageRecord
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let isUser = message.role == "user"
        HStack {
            if isUser { Spacer(minLength: 42) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                Text(message.content)
                    .font(DayNoteTypography.body)
                    .foregroundStyle(isUser ? Color.white : DayNoteTheme.primaryText(scheme))
                    .textSelection(.enabled)

                if let citations = message.citationsSummary, !citations.isEmpty {
                    Text(citations)
                        .font(.caption2)
                        .foregroundStyle(DayNoteTheme.primary(scheme))
                        .padding(.top, 2)
                }

                HStack(spacing: 6) {
                    if let agent = message.agentUsed, !isUser {
                        Text(agent.replacingOccurrences(of: "Agent", with: ""))
                            .font(.caption2)
                            .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                    }
                    Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(isUser ? Color.white.opacity(0.75) : DayNoteTheme.secondaryText(scheme))
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isUser ? AnyShapeStyle(DayNoteTheme.aiGradient(scheme)) : AnyShapeStyle(DayNoteTheme.surface(scheme)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isUser ? Color.clear : DayNoteTheme.border(scheme))
            )
            if !isUser { Spacer(minLength: 32) }
        }
    }
}

public struct ActionApprovalCard: View {
    public let proposal: ProposedAction
    public let language: AppLanguage
    public let onApprove: () -> Void
    public let onReject: () -> Void

    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let id = language == .indonesian
        DayNoteCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(proposal.humanTitle)
                        .font(DayNoteTypography.cardTitle)
                    Spacer()
                    RiskPill(risk: proposal.decision.effectiveRisk)
                }
                Text(proposal.decision.reason)
                    .font(DayNoteTypography.caption)
                    .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                HStack(spacing: 12) {
                    Button(role: .destructive, action: onReject) {
                        Text(id ? "Tolak" : "Decline")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button(action: onApprove) {
                        Text(id ? "Setujui & Jalankan" : "Approve & Run")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DayNoteTheme.primary(scheme))
                }
            }
        }
    }
}

public struct VoiceConversationSheet: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @EnvironmentObject private var assistant: AssistantCoordinator
    @EnvironmentObject private var voice: VoiceAssistantService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var lastReply: String = ""

    public init() {}

    public var body: some View {
        let prefs = store.fetchPreferences()
        let lang = prefs.defaultLanguage
        let id = lang == .indonesian

        NavigationStack {
            ZStack {
                DayNoteTheme.background(scheme).ignoresSafeArea()
                VStack(spacing: 24) {
                    Spacer()

                    AIOrbView(state: mappedOrbState, audioLevel: voice.audioLevel, size: 132) {
                        toggleListening(lang: lang, prefs: prefs)
                    }

                    AudioWaveformView(level: voice.audioLevel, isActive: voice.state == .listening)

                    Text(statusText(id: id))
                        .font(DayNoteTypography.sectionTitle)

                    if !voice.liveTranscript.isEmpty {
                        DayNoteCard {
                            Text(voice.liveTranscript)
                                .font(DayNoteTypography.body)
                        }
                        .padding(.horizontal)
                    }

                    if !lastReply.isEmpty {
                        DayNoteCard {
                            Text(lastReply)
                                .font(DayNoteTypography.subheadline)
                                .foregroundStyle(DayNoteTheme.secondaryText(scheme))
                        }
                        .padding(.horizontal)
                    }

                    if let err = voice.errorMessage {
                        Text(err)
                            .font(DayNoteTypography.caption)
                            .foregroundStyle(DayNoteTheme.urgentColor)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }

                    Text(id
                        ? "Locale aktif: \(voice.activeLocaleIdentifier) • Audio tidak disimpan permanen."
                        : "Active locale: \(voice.activeLocaleIdentifier) • Audio recordings are never stored permanently.")
                        .font(.caption2)
                        .foregroundStyle(DayNoteTheme.secondaryText(scheme))

                    Spacer()

                    HStack(spacing: 16) {
                        Button(id ? "Hentikan Suara" : "Stop Audio") {
                            voice.stopListening(triggerCallback: false)
                            voice.stopSpeaking()
                        }
                        .buttonStyle(.bordered)

                        Button(voice.state == .listening ? (id ? "Selesai Bicara" : "Finish Speaking") : (id ? "Mulai Bicara" : "Start Talking")) {
                            toggleListening(lang: lang, prefs: prefs)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DayNoteTheme.primary(scheme))
                    }
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(id ? "Asisten Suara" : "Voice Assistant")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(id ? "Tutup" : "Done") {
                        voice.stopListening(triggerCallback: false)
                        voice.stopSpeaking()
                        dismiss()
                    }
                }
            }
        }
    }

    private var mappedOrbState: AIOrbState {
        switch voice.state {
        case .listening: .listening
        case .processing: .thinking
        case .speaking: .speaking
        case .idle, .error: assistant.orbState
        }
    }

    private func statusText(id: Bool) -> String {
        switch voice.state {
        case .idle: id ? "Ketuk Orb untuk berbicara" : "Tap the Orb to speak"
        case .listening: id ? "Mendengarkan..." : "Listening..."
        case .processing: id ? "Memproses perintah..." : "Processing..."
        case .speaking: id ? "Menjawab..." : "Responding..."
        case .error: id ? "Perlu perhatian" : "Attention needed"
        }
    }

    private func toggleListening(lang: AppLanguage, prefs: UserPreference) {
        if voice.state == .listening {
            voice.stopListening(triggerCallback: true)
        } else {
            Task {
                await voice.startListening(language: lang) { transcript in
                    Task { @MainActor in
                        let reply = await assistant.sendMessage(
                            transcript,
                            store: store,
                            calendarService: app.calendarService,
                            notificationService: app.notificationService,
                            syncEngine: app.syncEngine,
                            backendClient: app.backendClient
                        )
                        lastReply = reply
                        let replyLang = AppLanguage(rawValue: assistant.activeConversation?.activeLanguageRaw ?? lang.rawValue) ?? lang
                        voice.speak(reply, language: replyLang, rate: prefs.voiceSpeakingRate, enabled: prefs.voiceEnabled && prefs.voiceAutoSpeakReplies)
                    }
                }
            }
        }
    }
}

public struct ConversationHistorySheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @EnvironmentObject private var assistant: AssistantCoordinator
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian
        let conversations = store.fetchConversations()

        NavigationStack {
            List {
                Button {
                    assistant.startNewConversation(in: store)
                    dismiss()
                } label: {
                    Label(id ? "Percakapan Baru" : "New Conversation", systemImage: "plus.bubble.fill")
                }

                ForEach(conversations, id: \.id) { conv in
                    Button {
                        assistant.activeConversation = conv
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(conv.title)
                                .font(DayNoteTypography.cardTitle)
                            Text("\(conv.messages?.count ?? 0) messages • \(conv.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(DayNoteTypography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(id ? "Riwayat Percakapan" : "Conversation History")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(id ? "Tutup" : "Close") { dismiss() } }
            }
        }
    }
}

public struct AIActionCenterLogSheet: View {
    @EnvironmentObject private var store: DayNoteStore
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        let logs = store.fetchActionLogs()
        NavigationStack {
            List {
                if logs.isEmpty {
                    Text("No AI actions recorded yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(logs, id: \.id) { log in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(log.toolName)
                                    .font(DayNoteTypography.cardTitle)
                                Spacer()
                                RiskPill(risk: log.riskLevel)
                            }
                            Text(log.resultSummary)
                                .font(DayNoteTypography.subheadline)
                            HStack {
                                Text(log.executionStatus.rawValue.uppercased())
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(log.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("AI Action Audit Log")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}

/// Dedicated Research & Writing Assistant Studio (spec §15).
/// Clearly separates document-grounded evidence, analytical suggestions, and drafts — never fabricates academic citations or DOIs.
public struct ResearchWritingStudioView: View {
    @EnvironmentObject private var app: AppContainer
    @EnvironmentObject private var store: DayNoteStore
    @EnvironmentObject private var assistant: AssistantCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var mode: StudioMode = .research
    @State private var topic: String = ""
    @State private var writingKind: WritingKind = .email
    @State private var outputText: String = ""
    @State private var citations: [RetrievedCitation] = []
    @State private var savedConfirmation: String?

    enum StudioMode: String, CaseIterable { case research = "Research", writing = "Writing" }

    public var body: some View {
        let lang = store.fetchPreferences().defaultLanguage
        let id = lang == .indonesian

        NavigationStack {
            Form {
                Picker("Mode", selection: $mode) {
                    ForEach(StudioMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)

                if mode == .writing {
                    Picker(id ? "Jenis Tulisan" : "Writing Format", selection: $writingKind) {
                        ForEach(WritingKind.allCases, id: \.self) { k in Text(k.title(lang)).tag(k) }
                    }
                }

                Section(id ? "Topik / Instruksi" : "Topic / Instructions") {
                    TextEditor(text: $topic)
                        .frame(minHeight: 90)
                }

                Section {
                    Button {
                        runStudio(lang: lang)
                    } label: {
                        Label(mode == .research ? (id ? "Susun Analisis & Outline Riset" : "Generate Research Outline & Matrix") : (id ? "Buat Draf Tulisan" : "Generate Writing Draft"), systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(topic.trimmed.isEmpty)
                }

                if !citations.isEmpty {
                    Section(id ? "Fakta Bersumber dari Dokumen Anda" : "Verified Sources from Your Library") {
                        ForEach(citations) { c in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(c.formattedAttribution(language: lang))
                                    .font(DayNoteTypography.caption)
                                    .foregroundStyle(.purple)
                                Text(c.excerpt)
                                    .font(DayNoteTypography.subheadline)
                            }
                        }
                    }
                }

                if !outputText.isEmpty {
                    Section(id ? "Hasil & Usulan Analisis" : "Draft & Analytical Suggestions") {
                        Text(outputText)
                            .font(DayNoteTypography.body)
                            .textSelection(.enabled)

                        Button(id ? "Simpan sebagai Catatan" : "Save as Note") {
                            let title = "\(mode == .research ? "Research" : writingKind.title(lang)): \(topic.prefix(36))"
                            _ = store.createNote(title: title, body: outputText, category: mode == .research ? .research : .work, folder: mode == .research ? "Research" : "Drafts")
                            savedConfirmation = id ? "Tersimpan ke Smart Notes." : "Saved to Smart Notes."
                        }
                    }
                }

                if let savedConfirmation {
                    Text(savedConfirmation).foregroundStyle(DayNoteTheme.lowColor)
                }
            }
            .navigationTitle(id ? "Studio Riset & Penulisan" : "Research & Writing")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(id ? "Tutup" : "Close") { dismiss() } }
            }
        }
    }

    private func runStudio(lang: AppLanguage) {
        let id = lang == .indonesian
        let retriever = KnowledgeRetriever()
        let chunks = store.fetchKnowledgeChunks().map(\.snapshot)
        citations = retriever.search(query: topic, in: chunks, limit: 5)

        if mode == .research {
            let sourceBlock = citations.isEmpty
                ? (id ? "- Belum ada dokumen relevan di Knowledge Library Anda. Impor PDF/DOCX/TXT di tab Memory agar analisis dapat mengutip sumber primer." : "- No matching documents found in your Knowledge Library yet. Import PDF/DOCX/TXT in the Memory tab for grounded citations.")
                : citations.map { "- \($0.formattedAttribution(language: lang)): \($0.excerpt)" }.joined(separator: "\n")

            outputText = id ? """
            # Outline Penelitian: \(topic)

            ## A. Informasi Bersumber dari Dokumen Anda
            \(sourceBlock)

            ## B. Struktur Kerangka & Metodologi (Usulan Penalaran)
            1. Rumusan Masalah & Pertanyaan Penelitian
            2. Tinjauan Literatur & Perbandingan Teori *(hanya gunakan referensi terverifikasi)*
            3. Desain Metodologi, Populasi/Sampel, dan Instrumen Pengumpulan Data
            4. Matriks Literatur (Penulis | Tahun | Metode | Temuan Utama | Keterbatasan)

            ## C. Usulan Analisis Research Gap
            - Identifikasi variabel atau konteks empiris yang belum dibahas oleh sumber di Bagian A.
            - *Catatan Integritas:* DayNote AI tidak membuat kutipan, DOI, atau nama jurnal fiktif.
            """ : """
            # Research Outline: \(topic)

            ## A. Evidence Grounded in Your Library
            \(sourceBlock)

            ## B. Proposed Structure & Methodology (Analytical Reasoning)
            1. Problem Statement & Research Questions
            2. Literature Review & Theoretical Comparison *(verified references only)*
            3. Methodology, Sampling Strategy, and Analytical Framework
            4. Literature Matrix (Author | Year | Method | Key Findings | Limitations)

            ## C. Suggested Research Gap Exploration
            - Cross-check unaddressed contexts or variables against the primary documents listed in Section A.
            - *Integrity Notice:* DayNote AI never fabricates citations, DOIs, or bibliographic metadata.
            """
        } else {
            let title = writingKind.title(lang)
            outputText = id ? """
            # Draf \(title)
            **Topik:** \(topic)

            ---
            \(writingKind == .email ? "Yth. [Penerima],\n\nTerkait \(topic), bersama ini saya sampaikan hal-hal berikut:\n1. [Poin utama]\n2. [Tindak lanjut yang diharapkan]\n\nTerima kasih atas perhatiannya.\nHormat saya,\n[Nama Anda]" : "## Ringkasan\n\(topic)\n\n## Poin Utama\n- [Poin 1]\n- [Poin 2]\n\n## Rekomendasi / Tindak Lanjut\n- [Langkah konkret]")
            """ : """
            # \(title) Draft
            **Topic:** \(topic)

            ---
            \(writingKind == .email ? "Dear [Recipient],\n\nRegarding \(topic), I would like to share the following update:\n1. [Key point]\n2. [Requested next step]\n\nBest regards,\n[Your Name]" : "## Summary\n\(topic)\n\n## Key Points\n- [Point 1]\n- [Point 2]\n\n## Recommended Next Steps\n- [Concrete action]")
            """
        }
    }
}
