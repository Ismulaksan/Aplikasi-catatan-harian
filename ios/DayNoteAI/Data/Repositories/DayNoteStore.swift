import Foundation
import SwiftData
import DayNoteCore

/// Unified local-first repository over SwiftData's 21 entities (spec §23, §24, §26, §27).
/// All Specialized Agents, Views, App Intents, and Widgets read/write through this single source
/// of truth so memory, search indexes, and tasks never diverge.
@MainActor
public final class DayNoteStore: ObservableObject {
    public let modelContext: ModelContext
    public private(set) var currentUser: UserAccount
    private let retriever = KnowledgeRetriever()
    private let memoryPolicy = MemoryPolicyEngine()
    private let documentProcessor = DocumentProcessor()

    /// Signals UI & widgets to refresh after programmatic or AI-driven mutations.
    @Published public var revision: Int = 0
    @Published public var lastErrorMessage: String?

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
        if let existing = try? modelContext.fetch(FetchDescriptor<UserAccount>()).first {
            self.currentUser = existing
        } else {
            let user = UserAccount(displayName: "", isLocalGuest: true)
            modelContext.insert(user)
            modelContext.insert(UserProfile(userID: user.id))
            modelContext.insert(UserPreference(userID: user.id))
            modelContext.insert(AutonomyRule(userID: user.id))
            modelContext.insert(NotificationPreference(userID: user.id))
            for provider in IntegrationProvider.allCases {
                let initial: IntegrationConnectionStatus = (provider == .appleSiri || provider == .appleWidgets) ? .connected : .notConnected
                modelContext.insert(IntegrationConnection(userID: user.id, provider: provider, status: initial))
            }
            try? modelContext.save()
            self.currentUser = user
        }
    }

    public var userID: UUID { currentUser.id }

    // MARK: - Account, Profile, Preferences, Autonomy, Notifications

    public func fetchProfile() -> UserProfile {
        let uid = userID
        let all = (try? modelContext.fetch(FetchDescriptor<UserProfile>())) ?? []
        if let found = all.first(where: { $0.userID == uid }) { return found }
        let created = UserProfile(userID: uid)
        modelContext.insert(created)
        save()
        return created
    }

    public func fetchPreferences() -> UserPreference {
        let uid = userID
        let all = (try? modelContext.fetch(FetchDescriptor<UserPreference>())) ?? []
        if let found = all.first(where: { $0.userID == uid }) { return found }
        let created = UserPreference(userID: uid)
        modelContext.insert(created)
        save()
        return created
    }

    public func fetchAutonomyRule() -> AutonomyRule {
        let uid = userID
        let all = (try? modelContext.fetch(FetchDescriptor<AutonomyRule>())) ?? []
        if let found = all.first(where: { $0.userID == uid }) { return found }
        let created = AutonomyRule(userID: uid)
        modelContext.insert(created)
        save()
        return created
    }

    public func fetchNotificationPreference() -> NotificationPreference {
        let uid = userID
        let all = (try? modelContext.fetch(FetchDescriptor<NotificationPreference>())) ?? []
        if let found = all.first(where: { $0.userID == uid }) { return found }
        let created = NotificationPreference(userID: uid)
        modelContext.insert(created)
        save()
        return created
    }

    // MARK: - Tasks & Projects

    public func fetchTasks() -> [TaskItem] {
        let uid = userID
        let desc = FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    @discardableResult
    public func createTask(
        title: String,
        details: String = "",
        category: String = "General",
        priority: TaskPriority = .medium,
        startDate: Date? = nil,
        dueDate: Date? = nil,
        hasDueTime: Bool = false,
        estimatedMinutes: Int? = nil,
        projectID: UUID? = nil,
        recurrence: RecurrenceRule? = nil,
        sourceNoteID: UUID? = nil
    ) -> TaskItem {
        let item = TaskItem(
            userID: userID,
            title: title.trimmed,
            details: details,
            category: category,
            priority: priority,
            startDate: startDate,
            dueDate: dueDate,
            hasDueTime: hasDueTime,
            estimatedMinutes: estimatedMinutes,
            projectID: projectID,
            sourceNoteID: sourceNoteID
        )
        item.recurrenceRule = recurrence
        modelContext.insert(item)
        save()
        return item
    }

    public func toggleTaskCompletion(_ task: TaskItem, calendar: Calendar = .current) {
        if task.status == .completed {
            task.status = .notStarted
        } else {
            task.status = .completed
            // Spawn next instance if recurring
            if let rule = task.recurrenceRule,
               let anchor = task.dueDate ?? task.startDate,
               let nextDue = rule.nextOccurrence(after: anchor, calendar: calendar) {
                let next = createTask(
                    title: task.title,
                    details: task.details,
                    category: task.category,
                    priority: task.priority,
                    dueDate: nextDue,
                    hasDueTime: task.hasDueTime,
                    estimatedMinutes: task.estimatedMinutes,
                    projectID: task.projectID,
                    recurrence: rule
                )
                next.notesText = task.notesText
            }
        }
        save()
    }

    public func addSubtask(to task: TaskItem, title: String) {
        let sub = SubtaskItem(userID: userID, title: title.trimmed, sortOrder: (task.subtasks?.count ?? 0), parentTask: task)
        modelContext.insert(sub)
        save()
    }

    public func deleteTask(_ task: TaskItem) {
        modelContext.delete(task)
        save()
    }

    public func fetchProjects() -> [ProjectRecord] {
        let uid = userID
        let desc = FetchDescriptor<ProjectRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    @discardableResult
    public func createProject(name: String, objective: String = "", details: String = "", deadline: Date? = nil) -> ProjectRecord {
        let project = ProjectRecord(userID: userID, name: name.trimmed, objective: objective, details: details, deadline: deadline)
        modelContext.insert(project)
        reindexKnowledge(sourceID: project.id, sourceType: .project, title: project.name, date: project.updatedAt, category: .project, text: "\(project.name)\n\(project.objective)\n\(project.details)\n\(project.decisionsLog)")
        save()
        return project
    }

    public func projectSnapshots() -> [ProjectSnapshot] {
        let tasks = fetchTasks()
        return fetchProjects().map { p in
            let linked = tasks.filter { $0.projectID == p.id && $0.status != .cancelled }
            let done = linked.filter { $0.status == .completed }.count
            return ProjectSnapshot(id: p.id, name: p.name, deadline: p.deadline, totalTasks: linked.count, completedTasks: done)
        }
    }

    // MARK: - Smart Notes & Knowledge Indexing

    public func fetchNotes() -> [NoteRecord] {
        let uid = userID
        let desc = FetchDescriptor<NoteRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    @discardableResult
    public func createNote(
        title: String,
        body: String,
        category: KnowledgeCategory = .personal,
        folder: String = "General",
        tags: [String] = [],
        projectID: UUID? = nil
    ) -> NoteRecord {
        let resolvedTitle = title.trimmed.isEmpty ? String(body.trimmed.prefix(48)) : title.trimmed
        let note = NoteRecord(userID: userID, title: resolvedTitle, bodyMarkdown: body, category: category, folderName: folder, tags: tags, projectID: projectID)
        modelContext.insert(note)
        reindexKnowledge(sourceID: note.id, sourceType: .note, title: note.title, date: note.updatedAt, category: category, text: "\(note.title)\n\n\(note.bodyMarkdown)")
        save()
        return note
    }

    public func updateNote(_ note: NoteRecord, title: String, body: String, category: KnowledgeCategory, folder: String, tags: [String]) {
        // Record history snapshot before overwriting
        var history = decodeNoteHistory(note)
        if note.title != title || note.bodyMarkdown != body {
            history.insert(NoteRevisionSnapshot(savedAt: note.updatedAt, title: note.title, bodyPreview: String(note.bodyMarkdown.prefix(180))), at: 0)
            if history.count > 20 { history = Array(history.prefix(20)) }
            if let data = try? JSONEncoder().encode(history), let str = String(data: data, encoding: .utf8) {
                note.historyJSON = str
            }
        }
        note.title = title.trimmed
        note.bodyMarkdown = body
        note.category = category
        note.folderName = folder.trimmed.isEmpty ? "General" : folder.trimmed
        note.tags = tags
        note.updatedAt = Date()
        reindexKnowledge(sourceID: note.id, sourceType: .note, title: note.title, date: note.updatedAt, category: category, text: "\(note.title)\n\n\(note.bodyMarkdown)")
        save()
    }

    public func deleteNote(_ note: NoteRecord) {
        purgeKnowledgeChunks(forSourceID: note.id)
        modelContext.delete(note)
        save()
    }

    public func decodeNoteHistory(_ note: NoteRecord) -> [NoteRevisionSnapshot] {
        guard let data = note.historyJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([NoteRevisionSnapshot].self, from: data)) ?? []
    }

    // MARK: - Journal

    public func fetchJournals() -> [JournalEntry] {
        let uid = userID
        let desc = FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    public func journalForDay(_ date: Date, calendar: Calendar = .current) -> JournalEntry {
        if let existing = fetchJournals().first(where: { calendar.isDate($0.date, inSameDayAs: date) }) {
            return existing
        }
        let created = JournalEntry(userID: userID, date: calendar.startOfDay(for: date))
        modelContext.insert(created)
        save()
        return created
    }

    public func saveJournal(_ entry: JournalEntry) {
        entry.updatedAt = Date()
        let combined = [
            entry.mainGoals, entry.todayPriorities, entry.importantActivities, entry.expectedAchievements,
            entry.completedActivities, entry.unfinishedTasks, entry.challenges, entry.lessonsLearned,
            entry.tomorrowPriorities, entry.gratitudeText,
        ].filter { !$0.trimmed.isEmpty }.joined(separator: "\n")
        let df = DateFormatter()
        df.dateStyle = .medium
        reindexKnowledge(sourceID: entry.id, sourceType: .journal, title: "Journal \(df.string(from: entry.date))", date: entry.date, category: .journal, text: combined)
        save()
    }

    // MARK: - Reminders & Calendar References

    public func fetchReminders() -> [ReminderRecord] {
        let uid = userID
        let desc = FetchDescriptor<ReminderRecord>(sortBy: [SortDescriptor(\.fireDate)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    @discardableResult
    public func createReminder(title: String, body: String = "", fireDate: Date, offsetMinutes: Int = 0, linkedTaskID: UUID? = nil) -> ReminderRecord {
        let rec = ReminderRecord(userID: userID, title: title.trimmed, body: body, fireDate: fireDate, offsetMinutes: offsetMinutes, linkedTaskID: linkedTaskID)
        modelContext.insert(rec)
        save()
        return rec
    }

    public func fetchCalendarReferences() -> [CalendarReference] {
        let uid = userID
        let desc = FetchDescriptor<CalendarReference>(sortBy: [SortDescriptor(\.startDate)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    @discardableResult
    public func createInternalEvent(
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        isMeeting: Bool = false,
        location: String? = nil,
        notes: String = "",
        linkedProjectID: UUID? = nil
    ) -> CalendarReference {
        let ref = CalendarReference(
            userID: userID,
            title: title.trimmed,
            startDate: start,
            endDate: max(end, start.addingTimeInterval(900)),
            isAllDay: isAllDay,
            isMeeting: isMeeting,
            location: location,
            notes: notes,
            source: .internalAgenda,
            linkedProjectID: linkedProjectID
        )
        modelContext.insert(ref)
        save()
        return ref
    }

    // MARK: - Conversations & Messages

    public func fetchConversations() -> [ConversationRecord] {
        let uid = userID
        let desc = FetchDescriptor<ConversationRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid && !$0.isArchived }
    }

    @discardableResult
    public func createConversation(title: String = "New Conversation", language: AppLanguage = .indonesian) -> ConversationRecord {
        let conv = ConversationRecord(userID: userID, title: title, language: language)
        modelContext.insert(conv)
        save()
        return conv
    }

    @discardableResult
    public func appendMessage(
        to conversation: ConversationRecord,
        role: String,
        content: String,
        agentUsed: String? = nil,
        inferenceTargetRaw: String? = nil,
        citationsSummary: String? = nil,
        actionID: UUID? = nil
    ) -> MessageRecord {
        let msg = MessageRecord(
            userID: userID,
            role: role,
            content: content,
            conversation: conversation,
            agentUsed: agentUsed,
            inferenceTargetRaw: inferenceTargetRaw,
            citationsSummary: citationsSummary,
            actionID: actionID
        )
        modelContext.insert(msg)
        if conversation.title == "New Conversation", role == "user" {
            conversation.title = String(content.trimmed.prefix(42))
        }
        conversation.updatedAt = Date()
        save()
        return msg
    }

    // MARK: - Personal Memory Engine (Spec §6)

    public func fetchMemories() -> [MemoryFact] {
        let uid = userID
        let desc = FetchDescriptor<MemoryFact>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    @discardableResult
    public func saveMemory(
        content: String,
        category: MemoryCategory? = nil,
        sourceKind: MemorySourceKind,
        sourceTitle: String = "Conversation",
        explicitApproval: ApprovalStatus? = nil,
        expiresAt: Date? = nil
    ) -> MemoryFact {
        let trimmed = content.trimmed
        let resolvedCategory = category ?? memoryPolicy.inferCategory(trimmed)
        let sensitivity = memoryPolicy.classifySensitivity(trimmed)
        let status = explicitApproval ?? memoryPolicy.initialApprovalStatus(
            source: sourceKind,
            sensitivity: sensitivity,
            autoApproveExplicitNonSensitive: fetchAutonomyRule().autoExecuteAuthorizedMemoryWrites
        )
        let fact = MemoryFact(
            userID: userID,
            content: trimmed,
            category: resolvedCategory,
            sourceKind: sourceKind,
            confidence: sourceKind == .inferred ? 0.65 : 0.95,
            approvalStatus: status,
            sensitivity: sensitivity,
            expiresAt: expiresAt
        )
        modelContext.insert(fact)
        let src = MemorySource(userID: userID, sourceType: sourceKind, referenceTitle: sourceTitle, excerpt: String(trimmed.prefix(160)), memoryFact: fact)
        modelContext.insert(src)
        if status == .approved {
            reindexKnowledge(sourceID: fact.id, sourceType: .memory, title: "Memory: \(resolvedCategory.rawValue)", date: fact.updatedAt, category: .personal, text: fact.content)
        }
        save()
        return fact
    }

    public func approveMemory(_ fact: MemoryFact) {
        fact.approvalStatus = .approved
        fact.updatedAt = Date()
        reindexKnowledge(sourceID: fact.id, sourceType: .memory, title: "Memory: \(fact.category.rawValue)", date: fact.updatedAt, category: .personal, text: fact.content)
        save()
    }

    /// Permanent deletion across store AND search index (spec §6.5).
    public func deleteMemoryPermanently(_ fact: MemoryFact) {
        purgeKnowledgeChunks(forSourceID: fact.id)
        modelContext.delete(fact)
        save()
    }

    // MARK: - Documents & Knowledge Chunks (Spec §14)

    public func fetchDocuments() -> [DocumentRecord] {
        let uid = userID
        let desc = FetchDescriptor<DocumentRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    public func importDocument(from sourceURL: URL, category: KnowledgeCategory = .documents) async -> DocumentRecord {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let docsDir = Self.documentsDirectory()
        let fileName = sourceURL.lastPathComponent
        let destName = "\(UUID().uuidString)_\(fileName)"
        let destURL = docsDir.appendingPathComponent(destName)
        var size: Int64 = 0
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destURL)
            let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
            size = (attrs[.size] as? Int64) ?? 0
        } catch {
            lastErrorMessage = error.localizedDescription
        }

        let record = DocumentRecord(
            userID: userID,
            title: sourceURL.deletingPathExtension().lastPathComponent,
            fileName: fileName,
            fileExtension: sourceURL.pathExtension,
            localRelativePath: destName,
            fileSizeBytes: size,
            category: category
        )
        record.processingStatus = .extracting
        modelContext.insert(record)
        save()

        let extracted = await documentProcessor.extractText(from: destURL)
        record.extractedText = extracted.text
        record.processingStatus = extracted.status
        record.processingError = extracted.errorMessage
        record.updatedAt = Date()

        if extracted.status == .indexed, !extracted.text.isEmpty {
            reindexKnowledge(
                sourceID: record.id,
                sourceType: .document,
                title: record.title,
                date: record.createdAt,
                category: category,
                text: extracted.text
            )
        }
        save()
        return record
    }

    public func deleteDocument(_ doc: DocumentRecord) {
        purgeKnowledgeChunks(forSourceID: doc.id)
        let url = Self.documentsDirectory().appendingPathComponent(doc.localRelativePath)
        try? FileManager.default.removeItem(at: url)
        modelContext.delete(doc)
        save()
    }

    public func fetchKnowledgeChunks() -> [KnowledgeChunk] {
        let uid = userID
        return ((try? modelContext.fetch(FetchDescriptor<KnowledgeChunk>())) ?? []).filter { $0.userID == uid }
    }

    public func reindexKnowledge(
        sourceID: UUID,
        sourceType: KnowledgeChunkSnapshot.SourceType,
        title: String,
        date: Date,
        category: KnowledgeCategory,
        text: String
    ) {
        purgeKnowledgeChunks(forSourceID: sourceID)
        let chunks = retriever.chunkText(text, sourceID: sourceID, sourceType: sourceType, sourceTitle: title, sourceDate: date, category: category)
        for chunk in chunks {
            let model = KnowledgeChunk(
                userID: userID,
                sourceID: chunk.sourceID,
                sourceType: chunk.sourceType,
                sourceTitle: chunk.sourceTitle,
                sourceDate: chunk.sourceDate,
                category: chunk.category,
                chunkIndex: chunk.chunkIndex,
                contentText: chunk.text
            )
            modelContext.insert(model)
        }
    }

    public func purgeKnowledgeChunks(forSourceID sourceID: UUID) {
        let uid = userID
        let all = ((try? modelContext.fetch(FetchDescriptor<KnowledgeChunk>())) ?? [])
            .filter { $0.userID == uid && $0.sourceID == sourceID }
        for chunk in all { modelContext.delete(chunk) }
    }

    // MARK: - Action Logs & Integrations

    public func fetchActionLogs() -> [AIActionLog] {
        let uid = userID
        let desc = FetchDescriptor<AIActionLog>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return ((try? modelContext.fetch(desc)) ?? []).filter { $0.userID == uid }
    }

    public func recordActionLog(
        actionID: UUID,
        tool: ActionToolName,
        risk: RiskLevel,
        status: ExecutionStatus,
        parameters: [String: String],
        resultSummary: String,
        errorMessage: String? = nil
    ) {
        let paramsJSON = (try? JSONEncoder().encode(parameters)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let log = AIActionLog(
            actionID: actionID,
            userID: userID,
            toolName: tool.rawValue,
            authorizationScope: tool.authorizationScope,
            riskLevel: risk,
            status: status,
            parametersJSON: paramsJSON,
            resultSummary: resultSummary,
            errorMessage: errorMessage
        )
        modelContext.insert(log)
        save()
    }

    public func fetchIntegrations() -> [IntegrationConnection] {
        let uid = userID
        return ((try? modelContext.fetch(FetchDescriptor<IntegrationConnection>())) ?? []).filter { $0.userID == uid }
    }

    // MARK: - Export & Account Deletion (Spec §26)

    public func exportAllUserDataJSON() throws -> Data {
        struct ExportBundle: Codable {
            var exportedAt: Date
            var userID: UUID
            var tasks: [TaskSnapshot]
            var projects: [ProjectSnapshot]
            var memories: [MemoryFactSnapshot]
            var noteTitles: [String]
            var documentTitles: [String]
            var journalCount: Int
        }
        let bundle = ExportBundle(
            exportedAt: Date(),
            userID: userID,
            tasks: fetchTasks().map(\.snapshot),
            projects: projectSnapshots(),
            memories: fetchMemories().map(\.snapshot),
            noteTitles: fetchNotes().map(\.title),
            documentTitles: fetchDocuments().map(\.title),
            journalCount: fetchJournals().count
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    /// Irreversibly deletes all local records, chunks, and imported files for the active user.
    public func deleteAllUserData() {
        for item in fetchTasks() { modelContext.delete(item) }
        for item in fetchProjects() { modelContext.delete(item) }
        for item in fetchNotes() { modelContext.delete(item) }
        for item in fetchJournals() { modelContext.delete(item) }
        for item in fetchReminders() { modelContext.delete(item) }
        for item in fetchCalendarReferences() { modelContext.delete(item) }
        for item in fetchConversations() { modelContext.delete(item) }
        for item in fetchMemories() { modelContext.delete(item) }
        for item in fetchDocuments() { deleteDocument(item) }
        for item in fetchKnowledgeChunks() { modelContext.delete(item) }
        for item in fetchActionLogs() { modelContext.delete(item) }
        save()
    }

    /// Explicitly labeled preview/testing sample data seeder (spec §32 #19). Never called automatically.
    public func seedLabeledPreviewData() {
        let now = Date()
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now
        let proj = createProject(name: "[Sample] Audit & Laporan SPI Q4", objective: "Finalisasi laporan pengendalian internal sebelum akhir minggu", deadline: cal.date(byAdding: .day, value: 4, to: now))
        _ = createTask(title: "[Sample] Selesaikan draf laporan SPI", priority: .urgent, dueDate: tomorrow, hasDueTime: false, estimatedMinutes: 90, projectID: proj.id)
        _ = createTask(title: "[Sample] Hubungi bagian keuangan untuk verifikasi", priority: .high, dueDate: tomorrow, hasDueTime: false, estimatedMinutes: 30, projectID: proj.id)
        _ = createNote(title: "[Sample] Catatan Rapat Koordinasi", body: "Besok saya harus menyelesaikan laporan SPI, menghubungi bagian keuangan, dan mengirim revisi artikel sebelum Jumat.", category: .meeting, projectID: proj.id)
        _ = createInternalEvent(title: "[Sample] Rapat Sinkronisasi Proyek", start: cal.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow) ?? tomorrow, end: cal.date(bySettingHour: 11, minute: 0, second: 0, of: tomorrow) ?? tomorrow, isMeeting: true, linkedProjectID: proj.id)
        _ = saveMemory(content: "[Sample] Jam kerja fokus utama pukul 09.00–12.00 WIB", category: .routine, sourceKind: .userManualEntry, sourceTitle: "Sample Preview Seed", explicitApproval: .approved)
    }

    // MARK: - Persistence Helpers

    public func save() {
        do {
            try modelContext.save()
            revision += 1
        } catch {
            lastErrorMessage = "Database save failed: \(error.localizedDescription)"
        }
    }

    public static func documentsDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("DayNoteDocuments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Shared SwiftData container using App Group when configured, falling back to local container.
    public static func makeSharedModelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(DayNoteSchema.allModels)
        if inMemory {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [config])
        }
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            allowsSave: true,
            groupContainer: .automatic,
            cloudKitDatabase: .none // Enable `.private("iCloud.ai.daynote.app")` after adding CloudKit capability in Xcode
        )
        return try ModelContainer(for: schema, configurations: [config])
    }
}
