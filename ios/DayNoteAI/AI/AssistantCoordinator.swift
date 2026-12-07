import Foundation
import DayNoteCore

public enum AIOrbState: String, Sendable, Equatable {
    case idle
    case listening
    case thinking
    case speaking
    case executing
    case confirmationRequired

    public func statusLabel(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.idle, .indonesian): "Siap membantu"
        case (.listening, .indonesian): "Mendengarkan..."
        case (.thinking, .indonesian): "Menganalisis konteks..."
        case (.speaking, .indonesian): "Berbicara..."
        case (.executing, .indonesian): "Menjalankan tindakan..."
        case (.confirmationRequired, .indonesian): "Menunggu konfirmasi Anda"
        case (.idle, .english): "Ready to assist"
        case (.listening, .english): "Listening..."
        case (.thinking, .english): "Thinking..."
        case (.speaking, .english): "Speaking..."
        case (.executing, .english): "Executing action..."
        case (.confirmationRequired, .english): "Confirmation required"
        }
    }
}

/// Top-level Assistant Coordinator binding UI, Multi-Agent Orchestrator, Hybrid Model Router,
/// Tool Execution Engine, Personal Memory, RAG, Voice, and Balanced Autonomy approvals.
@MainActor
public final class AssistantCoordinator: ObservableObject {
    @Published public var orbState: AIOrbState = .idle
    @Published public var activeConversation: ConversationRecord?
    @Published public var pendingApprovals: [ProposedAction] = []
    @Published public var lastRoutingSummary: String = ""
    @Published public var lastAgentUsed: SpecializedAgentKind = .personalAssistant
    @Published public var lastErrorMessage: String?

    private let orchestrator = MultiAgentOrchestrator()
    private let toolEngine = ToolExecutionEngine()
    private let foundationModels = FoundationModelsClient()
    private let consentManager = ConsentManager()

    public init() {}

    public func ensureActiveConversation(in store: DayNoteStore) -> ConversationRecord {
        if let active = activeConversation { return active }
        if let recent = store.fetchConversations().first {
            activeConversation = recent
            return recent
        }
        let created = store.createConversation(language: store.fetchPreferences().defaultLanguage)
        activeConversation = created
        return created
    }

    public func startNewConversation(in store: DayNoteStore) {
        let conv = store.createConversation(language: store.fetchPreferences().defaultLanguage)
        activeConversation = conv
        pendingApprovals.removeAll()
    }

    /// Processes a user text or voice turn end-to-end and returns the assistant's grounded reply.
    @discardableResult
    public func sendMessage(
        _ text: String,
        store: DayNoteStore,
        calendarService: CalendarService,
        notificationService: NotificationService,
        syncEngine: SyncEngine,
        backendClient: BackendAPIClient
    ) async -> String {
        let trimmed = text.trimmed
        guard !trimmed.isEmpty else { return "" }

        let conversation = ensureActiveConversation(in: store)
        store.appendMessage(to: conversation, role: "user", content: trimmed)

        orbState = .thinking
        lastErrorMessage = nil

        let prefs = store.fetchPreferences()
        let profile = store.fetchProfile()
        let autonomy = store.fetchAutonomyRule().configuration
        let onDeviceStatus = foundationModels.availabilityStatus()

        let internalEvents = store.fetchCalendarReferences().map(\.snapshot)
        let allEvents = internalEvents + calendarService.externalEvents
        let recentMsgs = (conversation.messages ?? [])
            .sorted { $0.createdAt < $1.createdAt }
            .suffix(8)
            .map { ($0.role, $0.content) }

        let context = OrchestratorContext(
            userID: store.userID,
            userDisplayName: profile.fullName.trimmed.isEmpty ? store.currentUser.displayName : profile.fullName,
            now: Date(),
            calendar: Calendar.current,
            languagePreference: prefs.languagePreference,
            defaultLanguage: prefs.defaultLanguage,
            lastReplyLanguage: AppLanguage(rawValue: conversation.activeLanguageRaw),
            personalityPreference: prefs.personalityMode,
            autonomyConfig: autonomy,
            workPreferences: profile.workPreferences,
            activeMemories: store.fetchMemories().map(\.snapshot),
            tasks: store.fetchTasks().map(\.snapshot),
            events: allEvents,
            projects: store.projectSnapshots(),
            journals: store.fetchJournals().map(\.snapshot),
            knowledgeChunks: store.fetchKnowledgeChunks().map(\.snapshot),
            recentMessages: recentMsgs,
            networkAvailable: syncEngine.isOnline,
            onDeviceModelAvailable: onDeviceStatus.isAvailable,
            cloudConfiguredAndAuthorized: backendClient.isConfiguredAndAuthenticated,
            routingMode: prefs.routingMode,
            cloudDataProcessingConsented: prefs.cloudAIProcessingConsented
        )

        let plan = orchestrator.orchestrate(message: trimmed, context: context)
        lastAgentUsed = plan.selectedAgent
        lastRoutingSummary = "\(plan.routing.target.rawValue) • \(plan.routing.reason)"
        conversation.activeLanguageRaw = plan.replyLanguage.rawValue
        conversation.activePersonalityRaw = plan.personality.resolvedMode.rawValue

        // Apply preference changes when explicitly asked by the user
        if plan.intent.kind == .changeLanguage, let newLang = plan.intent.slots.language {
            prefs.defaultLanguage = newLang
            store.save()
        } else if plan.intent.kind == .changePersonality, let newMode = plan.intent.slots.personality {
            prefs.personalityMode = newMode
            store.save()
        }

        // Execute auto-approved tools and enqueue gated actions for explicit user approval
        var executionNotes: [String] = []
        var awaitingAnyApproval = false

        for proposal in plan.proposedActions {
            switch proposal.decision.verdict {
            case .autoExecute:
                orbState = .executing
                let res = await toolEngine.execute(
                    proposal: proposal,
                    userApproved: true,
                    store: store,
                    notificationService: notificationService,
                    calendarService: calendarService,
                    syncEngine: syncEngine,
                    language: plan.replyLanguage
                )
                executionNotes.append(res.didSucceed ? "✓ \(res.summary)" : "✗ \(res.summary)")

            case .requireConfirmation:
                awaitingAnyApproval = true
                pendingApprovals.append(proposal)
                _ = await toolEngine.execute(
                    proposal: proposal,
                    userApproved: false,
                    store: store,
                    notificationService: notificationService,
                    calendarService: calendarService,
                    syncEngine: syncEngine,
                    language: plan.replyLanguage
                )

            case .denyScopeDisabled:
                let res = await toolEngine.execute(
                    proposal: proposal,
                    userApproved: false,
                    store: store,
                    notificationService: notificationService,
                    calendarService: calendarService,
                    syncEngine: syncEngine,
                    language: plan.replyLanguage
                )
                executionNotes.append("⊘ \(res.summary)")
            }
        }

        // Compose final response (with optional on-device or cloud LLM enrichment, strictly grounded)
        var finalReply = plan.groundedReply
        var usedTarget = plan.routing.target

        if !plan.needsClarification && plan.proposedActions.isEmpty {
            if let enhanced = await maybeEnhanceWithModel(
                plan: plan,
                userMessage: trimmed,
                conversationID: conversation.id,
                backendClient: backendClient
            ) {
                finalReply = enhanced.text
                usedTarget = enhanced.target
            }
        }

        if !executionNotes.isEmpty {
            finalReply = executionNotes.joined(separator: "\n")
        }

        let citationSummary = plan.retrievedCitations.isEmpty ? nil :
            plan.retrievedCitations.map { $0.formattedAttribution(language: plan.replyLanguage) }.joined(separator: " ")

        store.appendMessage(
            to: conversation,
            role: "assistant",
            content: finalReply,
            agentUsed: plan.selectedAgent.rawValue,
            inferenceTargetRaw: usedTarget.rawValue,
            citationsSummary: citationSummary,
            actionID: plan.proposedActions.first?.id
        )

        orbState = awaitingAnyApproval ? .confirmationRequired : .idle
        return finalReply
    }

    public func approvePendingAction(
        _ proposal: ProposedAction,
        store: DayNoteStore,
        calendarService: CalendarService,
        notificationService: NotificationService,
        syncEngine: SyncEngine
    ) async {
        pendingApprovals.removeAll { $0.id == proposal.id }
        orbState = .executing
        let lang = store.fetchPreferences().defaultLanguage
        let res = await toolEngine.execute(
            proposal: proposal,
            userApproved: true,
            store: store,
            notificationService: notificationService,
            calendarService: calendarService,
            syncEngine: syncEngine,
            language: lang
        )
        let conv = ensureActiveConversation(in: store)
        store.appendMessage(
            to: conv,
            role: "assistant",
            content: res.didSucceed ? "✓ \(res.summary)" : "✗ \(res.summary)",
            agentUsed: lastAgentUsed.rawValue,
            inferenceTargetRaw: InferenceTarget.localDeterministic.rawValue,
            actionID: proposal.id
        )
        orbState = pendingApprovals.isEmpty ? .idle : .confirmationRequired
    }

    public func rejectPendingAction(_ proposal: ProposedAction, store: DayNoteStore) {
        pendingApprovals.removeAll { $0.id == proposal.id }
        toolEngine.recordRejection(proposal: proposal, store: store)
        let conv = ensureActiveConversation(in: store)
        let lang = store.fetchPreferences().defaultLanguage
        let msg = lang == .indonesian
            ? "Tindakan \"\(proposal.humanTitle)\" dibatalkan sesuai pilihan Anda."
            : "Cancelled \"\(proposal.humanTitle)\" as requested."
        store.appendMessage(to: conv, role: "assistant", content: msg, agentUsed: lastAgentUsed.rawValue, actionID: proposal.id)
        orbState = pendingApprovals.isEmpty ? .idle : .confirmationRequired
    }

    private func maybeEnhanceWithModel(
        plan: OrchestrationPlan,
        userMessage: String,
        conversationID: UUID,
        backendClient: BackendAPIClient
    ) async -> (text: String, target: InferenceTarget)? {
        switch plan.routing.target {
        case .onDeviceFoundationModel:
            if let text = try? await foundationModels.generateResponse(systemInstructions: plan.llmSystemPrompt, userPrompt: userMessage) {
                return (text, .onDeviceFoundationModel)
            }
            return nil

        case .cloudAI:
            let safeMemories = consentManager.filterMemoriesForCloudTransmission(plan.relevantMemories).map(\.content)
            let req = BackendChatRequest(
                message: userMessage,
                language: plan.replyLanguage.rawValue,
                personality: plan.personality.resolvedMode.rawValue,
                systemPrompt: plan.llmSystemPrompt,
                conversationID: conversationID,
                allowedMemorySummaries: safeMemories
            )
            do {
                let res = try await backendClient.sendChat(req)
                return (res.reply, .cloudAI)
            } catch {
                lastErrorMessage = "Cloud AI fallback: \(error.localizedDescription)"
                if let text = try? await foundationModels.generateResponse(systemInstructions: plan.llmSystemPrompt, userPrompt: userMessage) {
                    return (text, .onDeviceFoundationModel)
                }
                return nil
            }

        case .localDeterministic:
            return nil
        }
    }
}
