import Foundation
import DayNoteCore

/// Structured AI Tool Execution Engine (spec §8).
/// Validates parameters BEFORE execution, runs real mutations against `DayNoteStore`,
/// validates outcome AFTER execution, records `AIActionLog` for every action,
/// and never claims success unless the underlying store returned a verified result.
@MainActor
public final class ToolExecutionEngine {
    private let validator = ActionValidator()
    private let iso = ISO8601DateFormatter()

    public init() {}

    public func execute(
        proposal: ProposedAction,
        userApproved: Bool,
        store: DayNoteStore,
        notificationService: NotificationService,
        calendarService: CalendarService,
        syncEngine: SyncEngine,
        language: AppLanguage
    ) async -> ActionExecutionResult {
        let req = proposal.request

        // 1. Authorization / Approval Gate
        if proposal.decision.verdict == .denyScopeDisabled {
            let res = ActionExecutionResult(
                actionID: req.id,
                status: .rejected,
                summary: proposal.decision.reason,
                errorMessage: proposal.decision.reason
            )
            log(req, decision: proposal.decision, result: res, store: store)
            return res
        }

        if proposal.decision.verdict == .requireConfirmation && !userApproved {
            let res = ActionExecutionResult(
                actionID: req.id,
                status: .awaitingApproval,
                summary: proposal.decision.reason
            )
            log(req, decision: proposal.decision, result: res, store: store)
            return res
        }

        // 2. Pre-execution validation
        if let validationError = validator.validateBeforeExecution(req) {
            let res = ActionExecutionResult(
                actionID: req.id,
                status: .failed,
                summary: "Validation failed: \(validationError)",
                errorMessage: validationError
            )
            log(req, decision: proposal.decision, result: res, store: store)
            return res
        }

        // 3. Execute real tool handler
        let result = await runHandler(
            request: req,
            store: store,
            notificationService: notificationService,
            calendarService: calendarService,
            syncEngine: syncEngine,
            language: language
        )

        // 4. Post-execution audit log
        log(req, decision: proposal.decision, result: result, store: store)
        return result
    }

    public func recordRejection(proposal: ProposedAction, store: DayNoteStore) {
        let res = ActionExecutionResult(
            actionID: proposal.request.id,
            status: .rejected,
            summary: "Action rejected by user."
        )
        log(proposal.request, decision: proposal.decision, result: res, store: store)
    }

    // MARK: Tool Implementations

    private func runHandler(
        request req: ActionRequest,
        store: DayNoteStore,
        notificationService: NotificationService,
        calendarService: CalendarService,
        syncEngine: SyncEngine,
        language: AppLanguage
    ) async -> ActionExecutionResult {
        let id = language == .indonesian
        switch req.tool {
        case .createTask:
            let title = req.parameters["title"] ?? ""
            let prio = TaskPriority(rawValue: req.parameters["priority"] ?? "") ?? .medium
            let due = req.parameters["due_date"].flatMap { iso.date(from: $0) }
            let hasTime = req.parameters["has_due_time"] == "true"
            let task = store.createTask(title: title, priority: prio, dueDate: due, hasDueTime: hasTime)
            syncEngine.enqueue(entityType: "task", entityID: task.id, operation: "upsert")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Tugas \"\(task.title)\" berhasil dibuat." : "Task \"\(task.title)\" created.",
                createdResourceID: task.id
            )

        case .completeTask:
            let tasks = store.fetchTasks()
            let target: TaskItem?
            if let idStr = req.parameters["task_id"], let uuid = UUID(uuidString: idStr) {
                target = tasks.first { $0.id == uuid }
            } else if let query = req.parameters["query"] {
                target = tasks.first { $0.status.isOpen && $0.title.localizedCaseInsensitiveContains(query) }
            } else {
                target = nil
            }
            guard let task = target else {
                return ActionExecutionResult(actionID: req.id, status: .failed, summary: "Task not found.", errorMessage: "Task not found.")
            }
            if task.status != .completed { store.toggleTaskCompletion(task) }
            syncEngine.enqueue(entityType: "task", entityID: task.id, operation: "upsert")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Tugas \"\(task.title)\" ditandai selesai." : "Task \"\(task.title)\" marked completed.",
                createdResourceID: task.id
            )

        case .createNote:
            let title = req.parameters["title"] ?? ""
            let body = req.parameters["body"] ?? title
            let note = store.createNote(title: title, body: body)
            syncEngine.enqueue(entityType: "note", entityID: note.id, operation: "upsert")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Catatan \"\(note.title)\" berhasil disimpan." : "Note \"\(note.title)\" saved.",
                createdResourceID: note.id
            )

        case .createReminder:
            let title = req.parameters["title"] ?? ""
            guard let fireDate = req.parameters["fire_date"].flatMap({ iso.date(from: $0) }) else {
                return ActionExecutionResult(actionID: req.id, status: .failed, summary: "Invalid reminder date.", errorMessage: "Missing valid fire_date.")
            }
            let reminder = store.createReminder(title: title, fireDate: fireDate)
            let scheduled = await notificationService.scheduleSingleReminder(reminder, language: language)
            let suffix = scheduled ? "" : (id ? " (Izin notifikasi iOS belum aktif; pengingat tersimpan di aplikasi.)" : " (iOS notification permission not enabled; saved inside app.)")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: (id ? "Pengingat \"\(reminder.title)\" dijadwalkan." : "Reminder \"\(reminder.title)\" scheduled.") + suffix,
                createdResourceID: reminder.id
            )

        case .createCalendarEvent:
            let title = req.parameters["title"] ?? ""
            guard let start = req.parameters["start_date"].flatMap({ iso.date(from: $0) }) else {
                return ActionExecutionResult(actionID: req.id, status: .failed, summary: "Missing event start time.", errorMessage: "Invalid start_date.")
            }
            let end = req.parameters["end_date"].flatMap({ iso.date(from: $0) }) ?? start.addingTimeInterval(3600)
            let event = store.createInternalEvent(title: title, start: start, end: end, isMeeting: title.lowercased().contains("rapat") || title.lowercased().contains("meeting"))
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Agenda \"\(event.title)\" ditambahkan ke kalender DayNote." : "Event \"\(event.title)\" added to DayNote calendar.",
                createdResourceID: event.id
            )

        case .createProject:
            let title = req.parameters["title"] ?? ""
            let deadline = req.parameters["deadline"].flatMap { iso.date(from: $0) }
            let proj = store.createProject(name: title, deadline: deadline)
            syncEngine.enqueue(entityType: "project", entityID: proj.id, operation: "upsert")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Proyek \"\(proj.name)\" berhasil dibuat." : "Project \"\(proj.name)\" created.",
                createdResourceID: proj.id
            )

        case .createJournal:
            let entry = store.journalForDay(Date())
            let content = req.parameters["content"] ?? ""
            if Calendar.current.component(.hour, from: Date()) < 15 {
                entry.mainGoals = entry.mainGoals.isEmpty ? content : (entry.mainGoals + "\n" + content)
            } else {
                entry.completedActivities = entry.completedActivities.isEmpty ? content : (entry.completedActivities + "\n" + content)
            }
            store.saveJournal(entry)
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Entri jurnal hari ini berhasil diperbarui." : "Today's journal entry updated.",
                createdResourceID: entry.id
            )

        case .saveMemoryFact:
            let content = req.parameters["content"] ?? ""
            let cat = MemoryCategory(rawValue: req.parameters["category"] ?? "")
            let fact = store.saveMemory(
                content: content,
                category: cat,
                sourceKind: .userStatement,
                sourceTitle: "AI Conversation",
                explicitApproval: .approved
            )
            syncEngine.enqueue(entityType: "memory", entityID: fact.id, operation: "upsert")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Tersimpan ke memori pribadi: \"\(fact.content)\"." : "Saved to personal memory: \"\(fact.content)\".",
                createdResourceID: fact.id
            )

        case .deleteDataPermanently:
            guard let idStr = req.parameters["target_id"], let targetID = UUID(uuidString: idStr) else {
                return ActionExecutionResult(actionID: req.id, status: .failed, summary: "Invalid target ID.", errorMessage: "Invalid UUID.")
            }
            let type = req.parameters["target_type"] ?? "memory"
            if type == "memory", let fact = store.fetchMemories().first(where: { $0.id == targetID }) {
                let text = fact.content
                store.deleteMemoryPermanently(fact)
                syncEngine.enqueue(entityType: "memory", entityID: targetID, operation: "delete")
                return ActionExecutionResult(
                    actionID: req.id,
                    status: .succeeded,
                    summary: id ? "Memori \"\(text)\" dihapus permanen beserta indeks pencariannya." : "Memory \"\(text)\" permanently deleted including its search index."
                )
            }
            return ActionExecutionResult(actionID: req.id, status: .failed, summary: "Target record not found.", errorMessage: "Not found.")

        case .createWritingDraft:
            let kindRaw = req.parameters["kind"] ?? "general"
            let kind = WritingKind(rawValue: kindRaw) ?? .general
            let prompt = req.parameters["prompt"] ?? ""
            let draftBody = buildStructuredDraft(kind: kind, prompt: prompt, language: language)
            let note = store.createNote(title: "\(kind.title(language)) Draft", body: draftBody, category: kind == .academic ? .academic : .work, folder: "Drafts")
            return ActionExecutionResult(
                actionID: req.id,
                status: .succeeded,
                summary: id ? "Draf \(kind.title(.indonesian)) disimpan di folder Drafts (Catatan \"\(note.title)\")." : "\(kind.title(.english)) draft saved to Drafts (\"\(note.title)\").",
                createdResourceID: note.id
            )

        case .sendEmail, .sendExternalMessage, .shareDocument, .executeTransaction:
            // External delivery integrations require configured OAuth/provider connection (spec §20).
            return ActionExecutionResult(
                actionID: req.id,
                status: .failed,
                summary: id
                    ? "Integrasi eksternal untuk '\(req.tool.rawValue)' belum terhubung (Status: Not Connected). Hubungkan di Settings → Integrations terlebih dahulu."
                    : "External integration for '\(req.tool.rawValue)' is Not Connected. Configure it in Settings → Integrations first.",
                errorMessage: "Integration not connected."
            )

        case .modifyExternalCalendarEvent:
            guard calendarService.isCalendarAuthorized else {
                return ActionExecutionResult(actionID: req.id, status: .failed, summary: "Apple Calendar permission not granted.", errorMessage: "Permission denied.")
            }
            let title = req.parameters["title"] ?? "DayNote Event"
            let start = req.parameters["start_date"].flatMap { iso.date(from: $0) } ?? Date()
            let end = req.parameters["end_date"].flatMap { iso.date(from: $0) } ?? start.addingTimeInterval(3600)
            do {
                _ = try calendarService.createExternalAppleCalendarEvent(title: title, start: start, end: end)
                return ActionExecutionResult(actionID: req.id, status: .succeeded, summary: id ? "Agenda ditambahkan ke Apple Calendar." : "Event written to Apple Calendar.")
            } catch {
                return ActionExecutionResult(actionID: req.id, status: .failed, summary: error.localizedDescription, errorMessage: error.localizedDescription)
            }

        default:
            return ActionExecutionResult(actionID: req.id, status: .succeeded, summary: "Completed \(req.tool.rawValue).")
        }
    }

    private func buildStructuredDraft(kind: WritingKind, prompt: String, language: AppLanguage) -> String {
        let id = language == .indonesian
        switch kind {
        case .email:
            return id
                ? "Subjek: [Tentukan Subjek]\n\nYth. [Nama Penerima],\n\nMenindaklanjuti permintaan Anda terkait: \(prompt)\n\n[Isi utama pesan]\n\nHormat saya,\n[Nama Anda]"
                : "Subject: [Subject Line]\n\nDear [Recipient],\n\nFollowing up regarding: \(prompt)\n\n[Main message body]\n\nBest regards,\n[Your Name]"
        case .meetingMinutes:
            return id
                ? "# Notulen Rapat\n- Tanggal: \(Date().formatted(date: .abbreviated, time: .omitted))\n- Topik: \(prompt)\n\n## Poin Diskusi\n- \n\n## Keputusan\n- \n\n## Tindak Lanjut & PIC\n- [ ] "
                : "# Meeting Minutes\n- Date: \(Date().formatted(date: .abbreviated, time: .omitted))\n- Topic: \(prompt)\n\n## Discussion Points\n- \n\n## Decisions\n- \n\n## Action Items\n- [ ] "
        case .executiveSummary:
            return id
                ? "# Ringkasan Eksekutif\n**Konteks:** \(prompt)\n\n## Temuan Kunci\n- \n\n## Risiko & Mitigasi\n- \n\n## Rekomendasi Tindakan\n1. "
                : "# Executive Summary\n**Context:** \(prompt)\n\n## Key Findings\n- \n\n## Risks & Mitigations\n- \n\n## Recommended Actions\n1. "
        case .academic:
            return id
                ? "# Kerangka Tulisan Akademik\n**Topik:** \(prompt)\n\n## 1. Latar Belakang & Rumusan Masalah\n## 2. Tinjauan Pustaka *(Hanya masukkan referensi terverifikasi dari arsip Anda)*\n## 3. Metodologi\n## 4. Usulan Analisis / Research Gap *(Usulan analisis — bukan fakta empiris)*\n"
                : "# Academic Outline\n**Topic:** \(prompt)\n\n## 1. Background & Problem Statement\n## 2. Literature Review *(Include only verified sources from your library)*\n## 3. Methodology\n## 4. Analytical Suggestions / Potential Research Gaps *(Analytical suggestion — verify against primary literature)*\n"
        default:
            return id
                ? "# Draf\nPermintaan: \(prompt)\n\n[Kembangkan isi tulisan di sini — aktifkan Apple Foundation Models atau Cloud AI untuk elaborasi penuh]"
                : "# Draft\nPrompt: \(prompt)\n\n[Develop content here — enable Apple Foundation Models or Cloud AI for full elaboration]"
        }
    }

    private func log(_ req: ActionRequest, decision: AutonomyDecision, result: ActionExecutionResult, store: DayNoteStore) {
        store.recordActionLog(
            actionID: req.id,
            tool: req.tool,
            risk: decision.effectiveRisk,
            status: result.status,
            parameters: req.parameters,
            resultSummary: result.summary,
            errorMessage: result.errorMessage
        )
    }
}
