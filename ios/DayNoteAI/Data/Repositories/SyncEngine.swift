import Foundation
import Network

public enum SyncState: Equatable, Sendable {
    case idle
    case offline(queuedCount: Int)
    case syncing
    case synced(Date)
    case conflictPreserved(String)
    case failed(String)

    public var statusLabel: String {
        switch self {
        case .idle: "Local Ready"
        case let .offline(n): n > 0 ? "Offline (\(n) queued)" : "Offline (Local First)"
        case .syncing: "Syncing..."
        case let .synced(d): "Synced \(d.formatted(date: .omitted, time: .shortened))"
        case .conflictPreserved: "Sync Conflict (Local Preserved)"
        case .failed: "Sync Failed (Local Safe)"
        }
    }
}

public struct PendingSyncOperation: Codable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var entityType: String
    public var entityID: UUID
    public var operation: String // "upsert" | "delete"
    public var payloadJSON: String
    public var createdAt: Date = Date()
}

/// Offline-first Sync Engine (spec §27 & §28).
/// Queues safe operations while offline and NEVER silently deletes or overwrites local records on failure.
@MainActor
public final class SyncEngine: ObservableObject {
    @Published public private(set) var isOnline: Bool = false
    @Published public private(set) var state: SyncState = .idle
    @Published public private(set) var pendingOperations: [PendingSyncOperation] = []

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "ai.daynote.network.monitor")
    private let queueStorageURL: URL

    public init() {
        let dir = DayNoteStore.documentsDirectory()
        self.queueStorageURL = dir.appendingPathComponent("pending_sync_queue.json")
        self.pendingOperations = Self.loadQueue(from: queueStorageURL)
        startMonitoring()
    }

    private func startMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isOnline = connected
                if !connected {
                    self.state = .offline(queuedCount: self.pendingOperations.count)
                } else if case .offline = self.state {
                    self.state = .idle
                }
            }
        }
        monitor.start(queue: queue)
    }

    public func enqueue(entityType: String, entityID: UUID, operation: String, payloadJSON: String = "{}") {
        let op = PendingSyncOperation(entityType: entityType, entityID: entityID, operation: operation, payloadJSON: payloadJSON)
        pendingOperations.append(op)
        persistQueue()
        if !isOnline {
            state = .offline(queuedCount: pendingOperations.count)
        }
    }

    /// Synchronizes queued operations with the configured backend without ever discarding local state on error.
    public func syncNow(using client: BackendAPIClient, isCloudSyncEnabled: Bool) async {
        guard isCloudSyncEnabled else {
            state = .idle
            return
        }
        guard isOnline else {
            state = .offline(queuedCount: pendingOperations.count)
            return
        }
        guard client.isConfiguredAndAuthenticated else {
            state = .failed("Backend server URL or sign-in session is not configured.")
            return
        }

        state = .syncing
        var remaining: [PendingSyncOperation] = []
        var failureReason: String?

        for op in pendingOperations {
            do {
                try await client.replaySyncOperation(op)
            } catch BackendAPIError.conflict(let msg) {
                // Spec §28: Preserve both versions / keep local intact on conflict.
                remaining.append(op)
                state = .conflictPreserved(msg)
                persistQueue(remaining)
                return
            } catch {
                remaining.append(op)
                failureReason = error.localizedDescription
            }
        }

        pendingOperations = remaining
        persistQueue()

        if let reason = failureReason {
            state = .failed(reason)
        } else {
            state = .synced(Date())
        }
    }

    private func persistQueue(_ ops: [PendingSyncOperation]? = nil) {
        let target = ops ?? pendingOperations
        if let data = try? JSONEncoder().encode(target) {
            try? data.write(to: queueStorageURL, options: [.atomic, .completeFileProtection])
        }
    }

    private static func loadQueue(from url: URL) -> [PendingSyncOperation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PendingSyncOperation].self, from: data)) ?? []
    }
}
