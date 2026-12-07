import Foundation

/// All structured tools supported by the AI Action Engine (spec §8).
public enum ActionToolName: String, Codable, CaseIterable, Sendable {
    // Low-risk local creation / read / summarization
    case createNote = "create_note"
    case updateNote = "update_note"
    case searchNotes = "search_notes"
    case createTask = "create_task"
    case completeTask = "complete_task"
    case createReminder = "create_reminder"
    case createJournal = "create_journal"
    case createProject = "create_project"
    case searchCalendarEvents = "search_calendar_events"
    case summarizeDocuments = "summarize_documents"
    case generateDailyReport = "generate_daily_report"
    case generateWeeklyReport = "generate_weekly_report"
    case generateMonthlyReport = "generate_monthly_report"
    case createWritingDraft = "create_writing_draft"
    case recallMemory = "recall_memory"

    // Medium-risk contextual mutations
    case updateTask = "update_task"
    case updateReminder = "update_reminder"
    case updateProject = "update_project"
    case createCalendarEvent = "create_calendar_event"
    case rescheduleCalendarEvent = "reschedule_calendar_event"
    case bulkUpdateTasks = "bulk_update_tasks"
    case saveMemoryFact = "save_memory_fact"

    // High-risk irreversible / external-consequence actions (NEVER auto-executed!)
    case deleteDataPermanently = "delete_data_permanently"
    case sendEmail = "send_email"
    case sendExternalMessage = "send_external_message"
    case shareDocument = "share_document"
    case modifyExternalCalendarEvent = "modify_external_calendar_event"
    case executeTransaction = "execute_transaction"

    /// Immutable minimum risk floor that cannot be overridden by AI prompts or user toggles.
    public var baselineRisk: RiskLevel {
        switch self {
        case .createNote, .updateNote, .searchNotes, .createTask, .completeTask, .createReminder,
             .createJournal, .createProject, .searchCalendarEvents, .summarizeDocuments,
             .generateDailyReport, .generateWeeklyReport, .generateMonthlyReport, .createWritingDraft,
             .recallMemory:
            return .low
        case .updateTask, .updateReminder, .updateProject, .createCalendarEvent,
             .rescheduleCalendarEvent, .bulkUpdateTasks, .saveMemoryFact:
            return .medium
        case .deleteDataPermanently, .sendEmail, .sendExternalMessage, .shareDocument,
             .modifyExternalCalendarEvent, .executeTransaction:
            return .high
        }
    }

    public var isReadOnly: Bool {
        switch self {
        case .searchNotes, .searchCalendarEvents, .summarizeDocuments, .generateDailyReport,
             .generateWeeklyReport, .generateMonthlyReport, .recallMemory:
            return true
        default:
            return false
        }
    }

    public var authorizationScope: String {
        switch self {
        case .createNote, .updateNote, .searchNotes: "notes"
        case .createTask, .updateTask, .completeTask, .bulkUpdateTasks: "tasks"
        case .createReminder, .updateReminder: "reminders"
        case .createJournal: "journal"
        case .createProject, .updateProject: "projects"
        case .createCalendarEvent, .searchCalendarEvents, .rescheduleCalendarEvent: "calendar.internal"
        case .modifyExternalCalendarEvent: "calendar.external"
        case .summarizeDocuments, .shareDocument: "documents"
        case .generateDailyReport, .generateWeeklyReport, .generateMonthlyReport: "reports"
        case .createWritingDraft: "writing"
        case .recallMemory, .saveMemoryFact: "memory"
        case .deleteDataPermanently: "data.destructive"
        case .sendEmail: "external.email"
        case .sendExternalMessage: "external.message"
        case .executeTransaction: "external.transaction"
        }
    }
}

/// User-configurable Balanced Autonomy settings (spec §8.1).
/// High-risk approval cannot be disabled — enforced structurally in `AutonomyPolicyEngine`.
public struct AutonomyConfiguration: Codable, Sendable, Equatable {
    public var autoExecuteLowRisk: Bool
    public var autoExecuteAuthorizedMemoryWrites: Bool
    public var confirmMediumRisk: Bool
    public var allowAutoTaskExtractionFromNotes: Bool
    public var allowedScopes: Set<String>
    /// Security boundary: always true regardless of decoded payload.
    public var requireApprovalForHighRisk: Bool { true }

    public init(
        autoExecuteLowRisk: Bool = true,
        autoExecuteAuthorizedMemoryWrites: Bool = false,
        confirmMediumRisk: Bool = true,
        allowAutoTaskExtractionFromNotes: Bool = false,
        allowedScopes: Set<String> = [
            "notes", "tasks", "reminders", "journal", "projects",
            "calendar.internal", "documents", "reports", "writing", "memory",
        ]
    ) {
        self.autoExecuteLowRisk = autoExecuteLowRisk
        self.autoExecuteAuthorizedMemoryWrites = autoExecuteAuthorizedMemoryWrites
        self.confirmMediumRisk = confirmMediumRisk
        self.allowAutoTaskExtractionFromNotes = allowAutoTaskExtractionFromNotes
        self.allowedScopes = allowedScopes
    }
}

/// Context passed when evaluating a specific tool invocation.
public struct ActionPolicyContext: Sendable, Equatable {
    public var tool: ActionToolName
    public var touchesExternalService: Bool
    public var changesImportantDeadline: Bool
    public var affectsMultipleItems: Bool
    public var isSensitiveMemory: Bool
    public var userExplicitlyRequestedMemorySave: Bool
    /// Even if an AI instruction asks to bypass confirmation, policy ignores it.
    public var aiRequestedBypass: Bool

    public init(
        tool: ActionToolName,
        touchesExternalService: Bool = false,
        changesImportantDeadline: Bool = false,
        affectsMultipleItems: Bool = false,
        isSensitiveMemory: Bool = false,
        userExplicitlyRequestedMemorySave: Bool = false,
        aiRequestedBypass: Bool = false
    ) {
        self.tool = tool
        self.touchesExternalService = touchesExternalService
        self.changesImportantDeadline = changesImportantDeadline
        self.affectsMultipleItems = affectsMultipleItems
        self.isSensitiveMemory = isSensitiveMemory
        self.userExplicitlyRequestedMemorySave = userExplicitlyRequestedMemorySave
        self.aiRequestedBypass = aiRequestedBypass
    }
}

public struct AutonomyDecision: Sendable, Equatable {
    public enum Verdict: String, Sendable, Codable {
        case autoExecute
        case requireConfirmation
        case denyScopeDisabled
    }

    public var verdict: Verdict
    public var effectiveRisk: RiskLevel
    public var reason: String
    public var requiresExplicitConsent: Bool
}

/// Enforces Balanced Autonomy rules and non-bypassable safety boundaries (spec §8.1 & §26).
public struct AutonomyPolicyEngine: Sendable {
    public init() {}

    public func evaluate(context: ActionPolicyContext, config: AutonomyConfiguration) -> AutonomyDecision {
        // Compute effective risk by elevating when context warrants it.
        var risk = context.tool.baselineRisk
        if context.touchesExternalService && !context.tool.isReadOnly {
            risk = .high
        } else if context.changesImportantDeadline || context.affectsMultipleItems {
            risk = max(risk, .medium)
        }
        if context.tool == .saveMemoryFact && context.isSensitiveMemory {
            risk = .high
        }

        // Read-only actions are always safe if scope is enabled.
        if context.tool.isReadOnly {
            guard config.allowedScopes.contains(context.tool.authorizationScope) else {
                return AutonomyDecision(
                    verdict: .denyScopeDisabled,
                    effectiveRisk: risk,
                    reason: "Scope '\(context.tool.authorizationScope)' is disabled by user privacy settings.",
                    requiresExplicitConsent: false
                )
            }
            return AutonomyDecision(verdict: .autoExecute, effectiveRisk: .low, reason: "Read-only authorized lookup.", requiresExplicitConsent: false)
        }

        // Non-bypassable HIGH RISK boundary (even if aiRequestedBypass == true).
        if risk == .high {
            let reason = context.isSensitiveMemory
                ? "Saving sensitive personal information requires explicit user approval."
                : "High-risk or external-consequence action always requires explicit user approval."
            return AutonomyDecision(
                verdict: .requireConfirmation,
                effectiveRisk: .high,
                reason: reason,
                requiresExplicitConsent: true
            )
        }

        // Scope check for non-high-risk writes.
        guard config.allowedScopes.contains(context.tool.authorizationScope) else {
            return AutonomyDecision(
                verdict: .denyScopeDisabled,
                effectiveRisk: risk,
                reason: "Authorization scope '\(context.tool.authorizationScope)' is currently disabled.",
                requiresExplicitConsent: false
            )
        }

        if risk == .medium {
            if context.tool == .saveMemoryFact && !context.isSensitiveMemory
                && context.userExplicitlyRequestedMemorySave && config.autoExecuteAuthorizedMemoryWrites {
                return AutonomyDecision(
                    verdict: .autoExecute,
                    effectiveRisk: .medium,
                    reason: "Explicit user memory request authorized by preference.",
                    requiresExplicitConsent: false
                )
            }
            if config.confirmMediumRisk {
                return AutonomyDecision(
                    verdict: .requireConfirmation,
                    effectiveRisk: .medium,
                    reason: "Medium-risk action requires user confirmation.",
                    requiresExplicitConsent: false
                )
            }
            return AutonomyDecision(
                verdict: .autoExecute,
                effectiveRisk: .medium,
                reason: "Medium-risk auto-execution enabled by user configuration.",
                requiresExplicitConsent: false
            )
        }

        // LOW RISK
        if config.autoExecuteLowRisk {
            return AutonomyDecision(
                verdict: .autoExecute,
                effectiveRisk: .low,
                reason: "Low-risk routine action authorized.",
                requiresExplicitConsent: false
            )
        } else {
            return AutonomyDecision(
                verdict: .requireConfirmation,
                effectiveRisk: .low,
                reason: "User disabled automatic low-risk execution.",
                requiresExplicitConsent: false
            )
        }
    }
}
