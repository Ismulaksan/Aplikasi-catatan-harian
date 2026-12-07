import Foundation

/// Structured AI Action Envelope (spec §8).
/// Every action has an ID, User ID, parameters, scope, risk level, status, result, timestamp & audit trail.
public struct ActionRequest: Sendable, Identifiable, Equatable, Codable {
    public var id: UUID
    public var userID: UUID
    public var tool: ActionToolName
    public var parameters: [String: String]
    public var policyContext: ActionPolicyContextSummary
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        userID: UUID,
        tool: ActionToolName,
        parameters: [String: String],
        policyContext: ActionPolicyContextSummary = ActionPolicyContextSummary(),
        createdAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.tool = tool
        self.parameters = parameters
        self.policyContext = policyContext
        self.createdAt = createdAt
    }

    public func toPolicyContext() -> ActionPolicyContext {
        ActionPolicyContext(
            tool: tool,
            touchesExternalService: policyContext.touchesExternalService,
            changesImportantDeadline: policyContext.changesImportantDeadline,
            affectsMultipleItems: policyContext.affectsMultipleItems,
            isSensitiveMemory: policyContext.isSensitiveMemory,
            userExplicitlyRequestedMemorySave: policyContext.userExplicitlyRequestedMemorySave,
            aiRequestedBypass: policyContext.aiRequestedBypass
        )
    }
}

public struct ActionPolicyContextSummary: Sendable, Equatable, Codable {
    public var touchesExternalService: Bool
    public var changesImportantDeadline: Bool
    public var affectsMultipleItems: Bool
    public var isSensitiveMemory: Bool
    public var userExplicitlyRequestedMemorySave: Bool
    public var aiRequestedBypass: Bool

    public init(
        touchesExternalService: Bool = false,
        changesImportantDeadline: Bool = false,
        affectsMultipleItems: Bool = false,
        isSensitiveMemory: Bool = false,
        userExplicitlyRequestedMemorySave: Bool = false,
        aiRequestedBypass: Bool = false
    ) {
        self.touchesExternalService = touchesExternalService
        self.changesImportantDeadline = changesImportantDeadline
        self.affectsMultipleItems = affectsMultipleItems
        self.isSensitiveMemory = isSensitiveMemory
        self.userExplicitlyRequestedMemorySave = userExplicitlyRequestedMemorySave
        self.aiRequestedBypass = aiRequestedBypass
    }
}

public struct ActionExecutionResult: Sendable, Equatable, Codable {
    public var actionID: UUID
    public var status: ExecutionStatus
    public var summary: String
    public var createdResourceID: UUID?
    public var errorMessage: String?
    public var executedAt: Date

    public init(
        actionID: UUID,
        status: ExecutionStatus,
        summary: String,
        createdResourceID: UUID? = nil,
        errorMessage: String? = nil,
        executedAt: Date = Date()
    ) {
        self.actionID = actionID
        self.status = status
        self.summary = summary
        self.createdResourceID = createdResourceID
        self.errorMessage = errorMessage
        self.executedAt = executedAt
    }

    public var didSucceed: Bool { status == .succeeded }
}

public struct ActionAuditEntry: Sendable, Identifiable, Equatable, Codable {
    public var id: UUID
    public var actionID: UUID
    public var userID: UUID
    public var tool: ActionToolName
    public var authorizationScope: String
    public var riskLevel: RiskLevel
    public var status: ExecutionStatus
    public var parametersJSON: String
    public var resultSummary: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        actionID: UUID,
        userID: UUID,
        tool: ActionToolName,
        authorizationScope: String,
        riskLevel: RiskLevel,
        status: ExecutionStatus,
        parametersJSON: String,
        resultSummary: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.actionID = actionID
        self.userID = userID
        self.tool = tool
        self.authorizationScope = authorizationScope
        self.riskLevel = riskLevel
        self.status = status
        self.parametersJSON = parametersJSON
        self.resultSummary = resultSummary
        self.timestamp = timestamp
    }
}

/// Validates tool parameters before execution (spec §8: "Setiap tindakan harus divalidasi sebelum dan sesudah eksekusi").
public struct ActionValidator: Sendable {
    public init() {}

    public func validateBeforeExecution(_ request: ActionRequest) -> String? {
        switch request.tool {
        case .createTask, .createProject, .createReminder, .createCalendarEvent:
            if (request.parameters["title"] ?? "").trimmed.isEmpty {
                return "Missing required parameter: title."
            }
        case .createNote:
            let hasTitle = !(request.parameters["title"] ?? "").trimmed.isEmpty
            let hasBody = !(request.parameters["body"] ?? "").trimmed.isEmpty
            if !hasTitle && !hasBody {
                return "Missing required parameter: title or body."
            }
        case .saveMemoryFact:
            if (request.parameters["content"] ?? "").trimmed.isEmpty {
                return "Missing required parameter: content."
            }
        case .completeTask:
            let hasID = !(request.parameters["task_id"] ?? "").trimmed.isEmpty
            let hasQuery = !(request.parameters["query"] ?? "").trimmed.isEmpty
            if !hasID && !hasQuery {
                return "Missing target task identifier or title."
            }
        case .deleteDataPermanently:
            if (request.parameters["target_id"] ?? "").trimmed.isEmpty {
                return "Missing target_id for permanent deletion."
            }
        case .sendEmail, .sendExternalMessage:
            if (request.parameters["recipient"] ?? "").trimmed.isEmpty || (request.parameters["body"] ?? "").trimmed.isEmpty {
                return "Missing recipient or message body."
            }
        default:
            break
        }
        return nil
    }
}
