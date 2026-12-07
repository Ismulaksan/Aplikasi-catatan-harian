import Foundation
import DayNoteCore

/// Central privacy & consent boundary (spec §26).
/// Ensures:
/// - Cloud AI receives zero data unless the user explicitly opted in AND is not in Local-Only mode.
/// - Sensitive personal facts never leave the device.
/// - Voice recordings are never persisted on disk by default.
public struct ConsentSnapshot: Sendable, Equatable {
    public var cloudAIProcessingConsented: Bool
    public var localOnlyMode: Bool
    public var allowMemoryPersonalization: Bool
    public var allowDocumentIndexing: Bool

    public init(
        cloudAIProcessingConsented: Bool,
        localOnlyMode: Bool,
        allowMemoryPersonalization: Bool = true,
        allowDocumentIndexing: Bool = true
    ) {
        self.cloudAIProcessingConsented = cloudAIProcessingConsented
        self.localOnlyMode = localOnlyMode
        self.allowMemoryPersonalization = allowMemoryPersonalization
        self.allowDocumentIndexing = allowDocumentIndexing
    }

    public var canTransmitToCloudAI: Bool {
        cloudAIProcessingConsented && !localOnlyMode
    }
}

public final class ConsentManager: Sendable {
    public init() {}

    public func snapshot(from preferences: UserPreference) -> ConsentSnapshot {
        ConsentSnapshot(
            cloudAIProcessingConsented: preferences.cloudAIProcessingConsented,
            localOnlyMode: preferences.routingMode == .localOnly
        )
    }

    /// Strips unapproved, expired, or sensitive memories before sending context to a cloud provider.
    public func filterMemoriesForCloudTransmission(_ memories: [MemoryFactSnapshot], now: Date = Date()) -> [MemoryFactSnapshot] {
        memories.filter { $0.isActive(at: now) && $0.sensitivity < .sensitive }
    }
}
