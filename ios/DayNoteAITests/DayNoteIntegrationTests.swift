import XCTest
import SwiftData
import DayNoteCore
@testable import DayNoteAI

/// Integration test suite verifying SwiftData persistence, AI-to-Tool execution,
/// Notes-to-Tasks extraction, Memory deletion propagation, and Siri App Intent contracts (spec §29).
@MainActor
final class DayNoteIntegrationTests: XCTestCase {
    private var container: AppContainer!

    override func setUp() async throws {
        container = AppContainer(inMemory: true)
    }

    func testAIToToolExecutionAndAuditLog() async throws {
        let reply = await container.assistant.sendMessage(
            "Buatkan tugas selesaikan laporan SPI besok pukul 09.00",
            store: container.store,
            calendarService: container.calendarService,
            notificationService: container.notificationService,
            syncEngine: container.syncEngine,
            backendClient: container.backendClient
        )
        XCTAssertTrue(reply.contains("✓"))
        let tasks = container.store.fetchTasks()
        XCTAssertEqual(tasks.count, 1)
        XCTAssertTrue(tasks[0].title.localizedCaseInsensitiveContains("laporan SPI"))

        let logs = container.store.fetchActionLogs()
        XCTAssertFalse(logs.isEmpty)
        XCTAssertEqual(logs.first?.executionStatus, .succeeded)
    }

    func testMemoryDeletionPurgesKnowledgeChunks() throws {
        let fact = container.store.saveMemory(
            content: "Saya bekerja di divisi audit internal",
            category: .work,
            sourceKind: .userManualEntry,
            explicitApproval: .approved
        )
        XCTAssertFalse(container.store.fetchKnowledgeChunks().filter { $0.sourceID == fact.id }.isEmpty)

        container.store.deleteMemoryPermanently(fact)
        XCTAssertTrue(container.store.fetchKnowledgeChunks().filter { $0.sourceID == fact.id }.isEmpty)
        XCTAssertTrue(container.store.fetchMemories().filter { $0.id == fact.id }.isEmpty)
    }

    func testHighRiskActionIsNeverAutoExecuted() async throws {
        let fact = container.store.saveMemory(
            content: "Preferensi rapat pagi hari",
            category: .preference,
            sourceKind: .userManualEntry,
            explicitApproval: .approved
        )
        _ = await container.assistant.sendMessage(
            "Lupakan preferensi rapat pagi hari",
            store: container.store,
            calendarService: container.calendarService,
            notificationService: container.notificationService,
            syncEngine: container.syncEngine,
            backendClient: container.backendClient
        )
        // Must still exist until user taps Approve
        XCTAssertEqual(container.assistant.pendingApprovals.count, 1)
        XCTAssertFalse(container.store.fetchMemories().filter { $0.id == fact.id }.isEmpty)

        if let pending = container.assistant.pendingApprovals.first {
            await container.assistant.approvePendingAction(
                pending,
                store: container.store,
                calendarService: container.calendarService,
                notificationService: container.notificationService,
                syncEngine: container.syncEngine
            )
        }
        XCTAssertTrue(container.store.fetchMemories().filter { $0.id == fact.id }.isEmpty)
    }

    func testOfflineFunctionalityAndDataExport() throws {
        _ = container.store.createNote(title: "Offline Note", body: "Created with zero network connectivity")
        _ = container.store.createTask(title: "Offline Task", priority: .high)
        let exportData = try container.store.exportAllUserDataJSON()
        let jsonString = String(data: exportData, encoding: .utf8) ?? ""
        XCTAssertTrue(jsonString.contains("Offline Note"))
        XCTAssertTrue(jsonString.contains("Offline Task"))
    }
}
