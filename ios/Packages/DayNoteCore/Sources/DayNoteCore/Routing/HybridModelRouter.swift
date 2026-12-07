import Foundation

public enum InferenceTarget: String, Codable, Sendable {
    case onDeviceFoundationModel
    case cloudAI
    case localDeterministic
}

public enum TaskComplexity: String, Codable, Sendable, Comparable {
    case light, moderate, complex

    var rank: Int {
        switch self {
        case .light: 0
        case .moderate: 1
        case .complex: 2
        }
    }

    public static func < (lhs: TaskComplexity, rhs: TaskComplexity) -> Bool { lhs.rank < rhs.rank }
}

public enum PreferredRoutingMode: String, Codable, CaseIterable, Sendable {
    case hybridAuto
    case localOnly
    case cloudPreferred
}

public struct RoutingRequest: Sendable, Equatable {
    public var intent: AssistantIntentKind
    public var complexity: TaskComplexity
    public var estimatedTokens: Int
    public var containsSensitiveData: Bool
    public var networkAvailable: Bool
    public var onDeviceModelAvailable: Bool
    public var cloudConfiguredAndAuthorized: Bool
    public var userMode: PreferredRoutingMode
    public var cloudDataProcessingConsented: Bool

    public init(
        intent: AssistantIntentKind,
        complexity: TaskComplexity,
        estimatedTokens: Int,
        containsSensitiveData: Bool = false,
        networkAvailable: Bool,
        onDeviceModelAvailable: Bool,
        cloudConfiguredAndAuthorized: Bool,
        userMode: PreferredRoutingMode = .hybridAuto,
        cloudDataProcessingConsented: Bool = false
    ) {
        self.intent = intent
        self.complexity = complexity
        self.estimatedTokens = estimatedTokens
        self.containsSensitiveData = containsSensitiveData
        self.networkAvailable = networkAvailable
        self.onDeviceModelAvailable = onDeviceModelAvailable
        self.cloudConfiguredAndAuthorized = cloudConfiguredAndAuthorized
        self.userMode = userMode
        self.cloudDataProcessingConsented = cloudDataProcessingConsented
    }
}

public struct RoutingDecision: Sendable, Equatable {
    public var target: InferenceTarget
    public var fallbackTarget: InferenceTarget
    public var reason: String
    public var privacyProtectedLocally: Bool
    public var isDegradedOffline: Bool
}

/// Hybrid AI Model Router (spec §23.3): routes between Apple Foundation Models (on-device),
/// Modular Cloud AI Backend, and Deterministic Local Engine with transparent fallback.
public struct HybridModelRouter: Sendable {
    public static let onDeviceTokenLimit = 3_200

    public init() {}

    public func estimateComplexity(intent: AssistantIntentKind, promptLength: Int, contextChunks: Int) -> TaskComplexity {
        switch intent {
        case .greeting, .thanks, .help, .createTask, .createNote, .createReminder, .completeTask, .listTasks, .showSchedule, .changeLanguage, .changePersonality:
            return promptLength > 600 ? .moderate : .light
        case .draftWriting, .planWeek, .planMonth, .summarizeDocument, .prioritize:
            return .complex
        default:
            if promptLength > 1_200 || contextChunks >= 4 { return .complex }
            return .moderate
        }
    }

    public func route(_ req: RoutingRequest) -> RoutingDecision {
        let canUseCloud = req.networkAvailable
            && req.cloudConfiguredAndAuthorized
            && req.cloudDataProcessingConsented
            && req.userMode != .localOnly

        // 1. Strict Privacy / Local-only rule
        if req.userMode == .localOnly || req.containsSensitiveData {
            if req.onDeviceModelAvailable && req.estimatedTokens <= Self.onDeviceTokenLimit {
                return RoutingDecision(
                    target: .onDeviceFoundationModel,
                    fallbackTarget: .localDeterministic,
                    reason: req.containsSensitiveData
                        ? "Sensitive content kept on-device via Apple Foundation Models."
                        : "Local-only mode active; using Apple Foundation Models.",
                    privacyProtectedLocally: true,
                    isDegradedOffline: false
                )
            }
            return RoutingDecision(
                target: .localDeterministic,
                fallbackTarget: .localDeterministic,
                reason: req.containsSensitiveData
                    ? "Sensitive content processed locally with deterministic engine (no cloud transmission)."
                    : "Local-only mode active; on-device LLM unavailable, using local deterministic engine.",
                privacyProtectedLocally: true,
                isDegradedOffline: false
            )
        }

        // 2. User explicitly prefers cloud when available & consented
        if req.userMode == .cloudPreferred {
            if canUseCloud {
                return RoutingDecision(
                    target: .cloudAI,
                    fallbackTarget: req.onDeviceModelAvailable ? .onDeviceFoundationModel : .localDeterministic,
                    reason: "Cloud AI selected per user preference.",
                    privacyProtectedLocally: false,
                    isDegradedOffline: false
                )
            }
            return fallbackLocal(req, reasonPrefix: !req.networkAvailable ? "Offline" : "Cloud unavailable or unconsented")
        }

        // 3. Hybrid Auto routing
        let needsCloudReasoning = req.complexity == .complex || req.estimatedTokens > Self.onDeviceTokenLimit
        if needsCloudReasoning {
            if canUseCloud {
                return RoutingDecision(
                    target: .cloudAI,
                    fallbackTarget: req.onDeviceModelAvailable ? .onDeviceFoundationModel : .localDeterministic,
                    reason: "Complex reasoning or long context routed to Cloud AI.",
                    privacyProtectedLocally: false,
                    isDegradedOffline: false
                )
            }
            return fallbackLocal(req, reasonPrefix: !req.networkAvailable ? "Offline mode" : "Cloud backend not connected/consented")
        }

        // Light/moderate tasks prefer fast, private on-device AI first.
        if req.onDeviceModelAvailable {
            return RoutingDecision(
                target: .onDeviceFoundationModel,
                fallbackTarget: .localDeterministic,
                reason: "Light/moderate request handled on-device by Apple Foundation Models.",
                privacyProtectedLocally: true,
                isDegradedOffline: false
            )
        }

        if canUseCloud && req.complexity == .moderate {
            return RoutingDecision(
                target: .cloudAI,
                fallbackTarget: .localDeterministic,
                reason: "On-device model unavailable; routing moderate request to Cloud AI.",
                privacyProtectedLocally: false,
                isDegradedOffline: false
            )
        }

        return RoutingDecision(
            target: .localDeterministic,
            fallbackTarget: .localDeterministic,
            reason: "Processed locally using DayNote deterministic assistant engine.",
            privacyProtectedLocally: true,
            isDegradedOffline: !req.networkAvailable
        )
    }

    private func fallbackLocal(_ req: RoutingRequest, reasonPrefix: String) -> RoutingDecision {
        if req.onDeviceModelAvailable {
            return RoutingDecision(
                target: .onDeviceFoundationModel,
                fallbackTarget: .localDeterministic,
                reason: "\(reasonPrefix); transparently falling back to on-device Apple Foundation Models.",
                privacyProtectedLocally: true,
                isDegradedOffline: !req.networkAvailable
            )
        }
        return RoutingDecision(
            target: .localDeterministic,
            fallbackTarget: .localDeterministic,
            reason: "\(reasonPrefix); transparently falling back to local deterministic engine.",
            privacyProtectedLocally: true,
            isDegradedOffline: !req.networkAvailable
        )
    }
}
