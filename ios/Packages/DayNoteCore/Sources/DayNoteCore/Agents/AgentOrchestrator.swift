import Foundation

/// The 8 Specialized Agents coordinated by the Main Personal Assistant Agent (spec §7).
public enum SpecializedAgentKind: String, Codable, CaseIterable, Sendable {
    case personalAssistant = "PersonalAssistantAgent"
    case executiveAssistant = "ExecutiveAssistantAgent"
    case taskManagement = "TaskManagementAgent"
    case memory = "MemoryAgent"
    case research = "ResearchAgent"
    case writing = "WritingAgent"
    case calendar = "CalendarAgent"
    case journal = "JournalAgent"
    case insight = "InsightAgent"
}

/// Shared read-only context snapshot passed to all agents so no agent holds an out-of-sync copy of memory (spec §7).
public struct OrchestratorContext: Sendable {
    public var userID: UUID
    public var userDisplayName: String?
    public var now: Date
    public var calendar: Calendar
    public var languagePreference: LanguagePreference
    public var defaultLanguage: AppLanguage
    public var lastReplyLanguage: AppLanguage?
    public var personalityPreference: PersonalityMode
    public var autonomyConfig: AutonomyConfiguration
    public var workPreferences: WorkSchedulePreferences
    public var activeMemories: [MemoryFactSnapshot]
    public var tasks: [TaskSnapshot]
    public var events: [EventSnapshot]
    public var projects: [ProjectSnapshot]
    public var journals: [JournalSnapshot]
    public var knowledgeChunks: [KnowledgeChunkSnapshot]
    public var recentMessages: [(role: String, content: String)]
    public var networkAvailable: Bool
    public var onDeviceModelAvailable: Bool
    public var cloudConfiguredAndAuthorized: Bool
    public var routingMode: PreferredRoutingMode
    public var cloudDataProcessingConsented: Bool

    public init(
        userID: UUID,
        userDisplayName: String? = nil,
        now: Date = Date(),
        calendar: Calendar = .current,
        languagePreference: LanguagePreference = .automatic,
        defaultLanguage: AppLanguage = .indonesian,
        lastReplyLanguage: AppLanguage? = nil,
        personalityPreference: PersonalityMode = .adaptive,
        autonomyConfig: AutonomyConfiguration = AutonomyConfiguration(),
        workPreferences: WorkSchedulePreferences = WorkSchedulePreferences(),
        activeMemories: [MemoryFactSnapshot] = [],
        tasks: [TaskSnapshot] = [],
        events: [EventSnapshot] = [],
        projects: [ProjectSnapshot] = [],
        journals: [JournalSnapshot] = [],
        knowledgeChunks: [KnowledgeChunkSnapshot] = [],
        recentMessages: [(role: String, content: String)] = [],
        networkAvailable: Bool = false,
        onDeviceModelAvailable: Bool = false,
        cloudConfiguredAndAuthorized: Bool = false,
        routingMode: PreferredRoutingMode = .hybridAuto,
        cloudDataProcessingConsented: Bool = false
    ) {
        self.userID = userID
        self.userDisplayName = userDisplayName
        self.now = now
        self.calendar = calendar
        self.languagePreference = languagePreference
        self.defaultLanguage = defaultLanguage
        self.lastReplyLanguage = lastReplyLanguage
        self.personalityPreference = personalityPreference
        self.autonomyConfig = autonomyConfig
        self.workPreferences = workPreferences
        self.activeMemories = activeMemories
        self.tasks = tasks
        self.events = events
        self.projects = projects
        self.journals = journals
        self.knowledgeChunks = knowledgeChunks
        self.recentMessages = recentMessages
        self.networkAvailable = networkAvailable
        self.onDeviceModelAvailable = onDeviceModelAvailable
        self.cloudConfiguredAndAuthorized = cloudConfiguredAndAuthorized
        self.routingMode = routingMode
        self.cloudDataProcessingConsented = cloudDataProcessingConsented
    }
}

public struct ProposedAction: Sendable, Identifiable, Equatable {
    public var id: UUID { request.id }
    public var request: ActionRequest
    public var decision: AutonomyDecision
    public var humanTitle: String
}

/// Complete orchestrated plan returned by the Main Agent.
/// The host app (or backend) executes auto-approved actions, shows confirmation UI for gated actions,
/// and optionally enriches the response using FoundationModels or Cloud AI using `systemPrompt` & `groundedReply`.
public struct OrchestrationPlan: Sendable {
    public var intent: RecognizedIntent
    public var selectedAgent: SpecializedAgentKind
    public var replyLanguage: AppLanguage
    public var personality: PersonalityProfile
    public var routing: RoutingDecision
    public var retrievedCitations: [RetrievedCitation]
    public var relevantMemories: [MemoryFactSnapshot]
    public var proposedActions: [ProposedAction]
    public var needsClarification: Bool
    /// Grounded deterministic response strictly derived from actual user data (never fabricated).
    public var groundedReply: String
    /// Full system + grounded context prompt for LLM enhancement (on-device or cloud).
    public var llmSystemPrompt: String
}

/// Main Personal Assistant Orchestrator coordinating all 8 Specialized Agents (spec §7).
public struct MultiAgentOrchestrator: Sendable {
    private let languageResolver = LanguageResolver()
    private let personalityEngine = PersonalityEngine()
    private let router = HybridModelRouter()
    private let memoryPolicy = MemoryPolicyEngine()
    private let retriever = KnowledgeRetriever()
    private let autonomy = AutonomyPolicyEngine()
    private let planner = PersonalPlanner()
    private let reportEngine = ProductivityReportEngine()

    public init() {}

    public func orchestrate(message: String, context: OrchestratorContext) -> OrchestrationPlan {
        let intentRecognizer = IntentRecognizer(calendar: context.calendar, now: context.now)
        let intent = intentRecognizer.recognize(message)
        let replyLanguage = languageResolver.resolve(
            preference: context.languagePreference,
            message: message,
            lastReplyLanguage: context.lastReplyLanguage,
            defaultLanguage: context.defaultLanguage
        )
        let personality = personalityEngine.resolve(
            preference: context.personalityPreference,
            intent: intent.kind,
            message: message,
            language: replyLanguage
        )
        let agent = selectAgent(for: intent.kind, message: message)

        // Retrieve authorized active memories only (spec §6.5 & §26).
        let authorizedMemories = context.activeMemories.filter { $0.isActive(at: context.now) }
        let relevantMemories = matchRelevantMemories(query: message, from: authorizedMemories)

        // RAG retrieval across notes, documents, journals, projects.
        let searchQuery = intent.slots.query ?? message
        let citations = retriever.search(query: searchQuery, in: context.knowledgeChunks, limit: 4)

        let containsSensitive = memoryPolicy.classifySensitivity(message) >= .sensitive
            || relevantMemories.contains { $0.sensitivity >= .sensitive }

        let complexity = router.estimateComplexity(
            intent: intent.kind,
            promptLength: message.count,
            contextChunks: citations.count
        )
        let estimatedTokens = message.approximateTokenCount
            + citations.reduce(0) { $0 + $1.chunk.text.approximateTokenCount }
            + relevantMemories.reduce(0) { $0 + $1.content.approximateTokenCount }
            + 300

        let routing = router.route(RoutingRequest(
            intent: intent.kind,
            complexity: complexity,
            estimatedTokens: estimatedTokens,
            containsSensitiveData: containsSensitive,
            networkAvailable: context.networkAvailable,
            onDeviceModelAvailable: context.onDeviceModelAvailable,
            cloudConfiguredAndAuthorized: context.cloudConfiguredAndAuthorized,
            userMode: context.routingMode,
            cloudDataProcessingConsented: context.cloudDataProcessingConsented
        ))

        let (actions, reply, needsClarification) = dispatch(
            agent: agent,
            intent: intent,
            message: message,
            context: context,
            language: replyLanguage,
            personality: personality,
            memories: relevantMemories,
            citations: citations
        )

        let systemPrompt = buildLLMSystemPrompt(
            agent: agent,
            language: replyLanguage,
            personality: personality,
            memories: relevantMemories,
            citations: citations,
            groundedFacts: reply
        )

        return OrchestrationPlan(
            intent: intent,
            selectedAgent: agent,
            replyLanguage: replyLanguage,
            personality: personality,
            routing: routing,
            retrievedCitations: citations,
            relevantMemories: relevantMemories,
            proposedActions: actions,
            needsClarification: needsClarification,
            groundedReply: reply,
            llmSystemPrompt: systemPrompt
        )
    }

    public func selectAgent(for intent: AssistantIntentKind, message: String) -> SpecializedAgentKind {
        let lower = TextNormalizer.normalize(message)
        switch intent {
        case .planDay, .planWeek, .planMonth, .prioritize, .prepareMeeting:
            return .executiveAssistant
        case .createTask, .completeTask, .listTasks, .createReminder, .createProject:
            return .taskManagement
        case .remember, .forget, .recallMemory:
            return .memory
        case .searchNotes, .searchKnowledge, .summarizeDocument:
            return .research
        case .draftWriting:
            return .writing
        case .createEvent, .showSchedule:
            return .calendar
        case .createJournal:
            return .journal
        case .summarizeDay, .summarizeWeek, .summarizeMonth:
            return .insight
        case .createNote:
            return lower.contains("riset") || lower.contains("penelitian") || lower.contains("research") ? .research : .personalAssistant
        default:
            if lower.contains("penelitian") || lower.contains("riset") || lower.contains("research") || lower.contains("literatur") {
                return .research
            }
            if lower.contains("tulis") || lower.contains("email") || lower.contains("draft") || lower.contains("report") {
                return .writing
            }
            return .personalAssistant
        }
    }

    // MARK: Specialized Agent Dispatch (100% grounded in real user data)

    private func dispatch(
        agent: SpecializedAgentKind,
        intent: RecognizedIntent,
        message: String,
        context: OrchestratorContext,
        language: AppLanguage,
        personality: PersonalityProfile,
        memories: [MemoryFactSnapshot],
        citations: [RetrievedCitation]
    ) -> ([ProposedAction], String, Bool) {
        let id = language == .indonesian

        // Clarification gate — never guess missing or ambiguous targets/dates.
        if let reason = intent.clarificationNeeded {
            return ([], clarificationQuestion(reason: reason, intent: intent, language: language), true)
        }

        switch intent.kind {
        case .greeting:
            let greet = personalityEngine.timeOfDayGreeting(for: context.now, calendar: context.calendar, language: language, name: context.userDisplayName)
            let openCount = context.tasks.filter(\.isOpen).count
            let todayEvents = eventsForDay(context.now, context: context).count
            let detail = id
                ? "\(greet). Saat ini Anda memiliki \(openCount) tugas terbuka dan \(todayEvents) agenda hari ini. Apa yang ingin kita kerjakan?"
                : "\(greet). You currently have \(openCount) open task(s) and \(todayEvents) event(s) today. What would you like to focus on?"
            return ([], detail, false)

        case .thanks:
            return ([], id ? "Sama-sama! Beri tahu kapan pun Anda butuh bantuan lagi." : "You're welcome! Let me know whenever you need anything else.", false)

        case .help:
            let msg = id
                ? "Saya DayNote AI. Saya dapat membantu mencatat & mengekstrak tugas otomatis, mengelola proyek dan pengingat, menyusun rencana harian/mingguan/bulanan, memeriksa jadwal & konflik kalender, menganalisis dokumen Anda dengan sitasi sumber, menyusun tulisan, serta mengingat preferensi yang Anda izinkan."
                : "I'm DayNote AI. I can capture notes & extract tasks automatically, manage tasks/projects/reminders, build daily/weekly/monthly plans, check calendar conflicts, answer questions from your documents with source citations, draft writing, and remember information you explicitly authorize."
            return ([], msg, false)

        case .changeLanguage:
            let target = intent.slots.language ?? language
            let msg = target == .indonesian
                ? "Baik, saya akan berkomunikasi menggunakan Bahasa Indonesia."
                : "Understood, I will communicate in English."
            return ([], msg, false)

        case .changePersonality:
            let mode = intent.slots.personality ?? .adaptive
            let msg = id
                ? "Gaya komunikasi disesuaikan ke mode \(mode.title(.indonesian))."
                : "Communication style updated to \(mode.title(.english)) mode."
            return ([], msg, false)

        case .createTask:
            let title = intent.slots.title ?? message
            var params: [String: String] = ["title": title]
            if let prio = intent.slots.priority { params["priority"] = prio.rawValue }
            if let expr = intent.slots.date, !expr.needsConfirmation, let d = expr.date {
                params["due_date"] = d.ISO8601Format()
                params["has_due_time"] = expr.hasTime ? "true" : "false"
            }
            let proposed = propose(tool: .createTask, params: params, context: context, humanTitle: id ? "Buat tugas: \(title)" : "Create task: \(title)")
            let note = (intent.slots.date?.needsConfirmation == true)
                ? (id ? " (Tanggal masih bersifat perkiraan sehingga tenggat pasti belum ditetapkan.)" : " (Date expression was approximate, so no fixed deadline was assumed.)")
                : ""
            let msg = id
                ? "Menyiapkan pembuatan tugas \"\(title)\"\(note)"
                : "Preparing to create task \"\(title)\"\(note)"
            return ([proposed], msg, false)

        case .createNote:
            let body = intent.slots.body ?? message
            let title = String(body.prefix(48)).trimmed
            let proposed = propose(tool: .createNote, params: ["title": title, "body": body], context: context, humanTitle: id ? "Simpan catatan: \(title)" : "Save note: \(title)")
            return ([proposed], id ? "Menyimpan catatan \"\(title)\"." : "Saving note \"\(title)\".", false)

        case .createReminder:
            let title = intent.slots.title ?? message
            var params: [String: String] = ["title": title]
            if let d = intent.slots.date?.date { params["fire_date"] = d.ISO8601Format() }
            let proposed = propose(tool: .createReminder, params: params, context: context, humanTitle: id ? "Buat pengingat: \(title)" : "Create reminder: \(title)")
            return ([proposed], id ? "Menjadwalkan pengingat lokal untuk \"\(title)\"." : "Scheduling local reminder for \"\(title)\".", false)

        case .createEvent:
            let title = intent.slots.title ?? message
            var params: [String: String] = ["title": title]
            if let start = intent.slots.date?.date {
                params["start_date"] = start.ISO8601Format()
                params["end_date"] = start.addingTimeInterval(3600).ISO8601Format()
            }
            let proposed = propose(tool: .createCalendarEvent, params: params, context: context, humanTitle: id ? "Tambahkan agenda: \(title)" : "Add calendar event: \(title)")
            return ([proposed], id ? "Menyiapkan agenda \"\(title)\" di kalender internal DayNote." : "Preparing event \"\(title)\" on your DayNote calendar.", false)

        case .createProject:
            let title = intent.slots.title ?? message
            var params: [String: String] = ["title": title]
            if let d = intent.slots.date?.date, intent.slots.date?.needsConfirmation == false {
                params["deadline"] = d.ISO8601Format()
            }
            let proposed = propose(tool: .createProject, params: params, context: context, humanTitle: id ? "Buat proyek: \(title)" : "Create project: \(title)")
            return ([proposed], id ? "Menyiapkan proyek baru \"\(title)\"." : "Preparing new project \"\(title)\".", false)

        case .createJournal:
            let content = intent.slots.body ?? message
            let proposed = propose(tool: .createJournal, params: ["content": content], context: context, humanTitle: id ? "Simpan jurnal harian" : "Save daily journal")
            return ([proposed], id ? "Menyimpan entri jurnal harian Anda." : "Saving your daily journal entry.", false)

        case .completeTask:
            let query = intent.slots.query ?? ""
            let matched = matchTask(query: query, in: context.tasks.filter(\.isOpen))
            guard let task = matched else {
                return ([], id
                    ? "Saya tidak menemukan tugas terbuka yang cocok dengan \"\(query)\". Mohon sebutkan judul tugas yang lebih spesifik."
                    : "I couldn't find an open task matching \"\(query)\". Please specify the task title.", true)
            }
            let proposed = propose(tool: .completeTask, params: ["task_id": task.id.uuidString, "title": task.title], context: context, humanTitle: id ? "Selesaikan tugas: \(task.title)" : "Complete task: \(task.title)")
            return ([proposed], id ? "Menandai tugas \"\(task.title)\" sebagai selesai." : "Marking task \"\(task.title)\" as completed.", false)

        case .remember:
            let content = intent.slots.body ?? ""
            let sensitivity = memoryPolicy.classifySensitivity(content)
            let category = memoryPolicy.inferCategory(content)
            if let dup = memoryPolicy.findDuplicate(candidate: content, existing: context.activeMemories) {
                return ([], id
                    ? "Informasi serupa sudah tersimpan di memori Anda: \"\(dup.content)\"."
                    : "A similar fact is already saved in your memory: \"\(dup.content)\".", false)
            }
            let policyCtx = ActionPolicyContextSummary(
                isSensitiveMemory: sensitivity >= .sensitive,
                userExplicitlyRequestedMemorySave: true
            )
            let proposed = propose(
                tool: .saveMemoryFact,
                params: ["content": content, "category": category.rawValue, "sensitivity": sensitivity.rawValue],
                policyContext: policyCtx,
                context: context,
                humanTitle: id ? "Simpan ke memori (\(category.title(.indonesian)))" : "Save to memory (\(category.title(.english)))"
            )
            let msg = sensitivity >= .sensitive
                ? (id ? "Informasi ini terdeteksi sensitif. Mohon konfirmasi persetujuan eksplisit sebelum disimpan ke memori pribadi Anda."
                      : "This looks like sensitive information. Please confirm explicitly before I save it to your personal memory.")
                : (id ? "Siap menyimpan informasi ini ke memori pribadi Anda: \"\(content)\"."
                      : "Ready to store this in your personal memory: \"\(content)\".")
            return ([proposed], msg, false)

        case .forget:
            let query = intent.slots.query ?? ""
            let matched = matchMemory(query: query, in: context.activeMemories)
            guard let target = matched else {
                return ([], id
                    ? "Tidak ada entri memori yang cocok dengan \"\(query)\"."
                    : "No saved memory matched \"\(query)\".", false)
            }
            let proposed = propose(
                tool: .deleteDataPermanently,
                params: ["target_type": "memory", "target_id": target.id.uuidString, "summary": target.content],
                context: context,
                humanTitle: id ? "Hapus memori permanen: \(target.content)" : "Permanently delete memory: \(target.content)"
            )
            return ([proposed], id
                ? "Penghapusan memori bersifat permanen (termasuk indeks pencarian). Mohon konfirmasi penghapusan: \"\(target.content)\"."
                : "Deleting memory is permanent (including search indexes). Please confirm deleting: \"\(target.content)\".", false)

        case .recallMemory:
            let active = context.activeMemories.filter { $0.isActive(at: context.now) }
            if active.isEmpty {
                return ([], id
                    ? "Belum ada memori pribadi yang disetujui untuk saya ingat. Anda dapat menambahkan atau menyetujuinya di tab Memory."
                    : "You haven't approved any personal memories yet. You can add or approve memories in the Memory tab.", false)
            }
            let bullets = active.prefix(10).map { "• [\($0.category.title(language))] \($0.content)" }.joined(separator: "\n")
            return ([], (id ? "Berikut informasi yang Anda izinkan untuk saya ingat:\n" : "Here is what you have authorized me to remember:\n") + bullets, false)

        case .listTasks:
            let filter = intent.slots.taskFilter ?? .all
            let filtered = planner.prioritizer.filter(context.tasks, by: filter, now: context.now, calendar: context.calendar)
            if filtered.isEmpty {
                return ([], id
                    ? "Tidak ada tugas pada kategori \(filter.title(.indonesian))."
                    : "You have no tasks under \(filter.title(.english)).", false)
            }
            let lines = filtered.prefix(10).map { t -> String in
                let dueStr = t.dueDate.map { formatDate($0, hasTime: t.hasDueTime, language: language, calendar: context.calendar) } ?? (id ? "tanpa tenggat" : "no due date")
                return "• [\(t.priority.title(language))] \(t.title) — \(dueStr)"
            }.joined(separator: "\n")
            return ([], (id ? "Daftar tugas (\(filter.title(.indonesian)), \(filtered.count) item):\n" : "Tasks (\(filter.title(.english)), \(filtered.count) item(s)):\n") + lines, false)

        case .showSchedule:
            let targetDate = intent.slots.date?.date ?? context.now
            let dayEvents = eventsForDay(targetDate, context: context)
            let dateLabel = formatDate(targetDate, hasTime: false, language: language, calendar: context.calendar)
            if dayEvents.isEmpty {
                return ([], id
                    ? "Tidak ada agenda tercatat untuk \(dateLabel)."
                    : "No scheduled events recorded for \(dateLabel).", false)
            }
            let conflicts = planner.conflictDetector.detectConflicts(in: dayEvents)
            let lines = dayEvents.map { ev in
                let t = ev.isAllDay ? (id ? "Sepanjang hari" : "All day") : "\(formatTime(ev.start, calendar: context.calendar))–\(formatTime(ev.end, calendar: context.calendar))"
                return "• \(t): \(ev.title)"
            }.joined(separator: "\n")
            let warn = conflicts.isEmpty ? "" : (id ? "\n⚠️ Terdeteksi \(conflicts.count) benturan jadwal." : "\n⚠️ \(conflicts.count) schedule conflict(s) detected.")
            return ([], (id ? "Agenda untuk \(dateLabel):\n" : "Schedule for \(dateLabel):\n") + lines + warn, false)

        case .planDay:
            let targetDate = intent.slots.date?.date ?? context.now
            let plan = planner.buildDailyPlan(
                for: targetDate,
                tasks: context.tasks,
                events: context.events,
                preferences: context.workPreferences,
                calendar: context.calendar,
                now: context.now,
                language: language
            )
            return ([], formatDailyPlan(plan, language: language, calendar: context.calendar), false)

        case .planWeek:
            let targetDate = intent.slots.date?.date ?? context.now
            let plan = planner.buildWeeklyPlan(
                containing: targetDate,
                tasks: context.tasks,
                events: context.events,
                preferences: context.workPreferences,
                calendar: context.calendar,
                now: context.now,
                language: language
            )
            let goals = plan.weeklyGoals.isEmpty ? (id ? "Belum ada tugas terbuka." : "No open tasks.") : plan.weeklyGoals.map { "• \($0)" }.joined(separator: "\n")
            let conflictLine = plan.conflicts.isEmpty ? "" : (id ? "\n⚠️ \(plan.conflicts.count) benturan jadwal minggu ini." : "\n⚠️ \(plan.conflicts.count) conflict(s) this week.")
            return ([], (id ? "Rencana Mingguan — Target Utama:\n" : "Weekly Plan — Key Targets:\n") + goals + conflictLine, false)

        case .planMonth:
            let targetDate = intent.slots.date?.date ?? context.now
            let plan = planner.buildMonthlyPlan(containing: targetDate, tasks: context.tasks, projects: context.projects, calendar: context.calendar, now: context.now, language: language)
            let projLines = plan.projectSummaries.isEmpty
                ? (id ? "Belum ada proyek aktif." : "No active projects.")
                : plan.projectSummaries.map { p in
                    let pct = p.progress.map { "\(Int($0 * 100))%" } ?? (id ? "belum ada tugas" : "no tasks yet")
                    return "• \(p.name) (\(pct))"
                }.joined(separator: "\n")
            let warn = plan.warnings.isEmpty ? "" : ("\n" + plan.warnings.map { "⚠️ \($0)" }.joined(separator: "\n"))
            return ([], (id ? "Rencana Bulanan & Progres Proyek:\n" : "Monthly Plan & Project Progress:\n") + projLines + warn, false)

        case .prioritize:
            let ranked = planner.prioritizer.prioritize(context.tasks, now: context.now, calendar: context.calendar, language: language)
            if ranked.isEmpty {
                return ([], id ? "Tidak ada tugas terbuka untuk diprioritaskan." : "No open tasks to prioritize.", false)
            }
            let lines = ranked.prefix(5).enumerated().map { idx, item in
                "\(idx + 1). \(item.task.title) [\(item.task.priority.title(language))] — \(item.rationale)"
            }.joined(separator: "\n")
            return ([], "\(personality.greetingPrefix)\n\(lines)", false)

        case .prepareMeeting:
            let targetDate = intent.slots.date?.date ?? context.now
            let meetings = eventsForDay(targetDate, context: context).filter(\.isMeeting)
            let header = meetings.first.map { id ? "Persiapan untuk rapat \"\($0.title)\":" : "Preparation for \"\($0.title)\":" }
                ?? (id ? "Tidak ada rapat terjadwal pada tanggal tersebut, berikut daftar periksa umum:" : "No meeting found on that date; here is a general checklist:")
            var lines = [
                id ? "• Tinjau agenda dan tujuan rapat" : "• Review meeting agenda & goals",
                id ? "• Bawa catatan tindak lanjut dan materi pendukung" : "• Bring follow-up notes & supporting materials",
            ]
            if !citations.isEmpty {
                let refs = citations.prefix(2).map { $0.formattedAttribution(language: language, calendar: context.calendar) }.joined(separator: ", ")
                lines.append(id ? "• Referensi terkait ditemukan di arsip Anda: \(refs)" : "• Relevant notes found in your archive: \(refs)")
            }
            return ([], header + "\n" + lines.joined(separator: "\n"), false)

        case .summarizeDay:
            let rep = reportEngine.dailyReport(for: context.now, tasks: context.tasks, events: context.events, calendar: context.calendar, now: context.now, language: language)
            let summary = (id
                ? "Ringkasan Harian: \(rep.tasksCompleted) selesai, \(rep.tasksCreated) dibuat, \(rep.overdueTasks) terlambat, \(rep.eventsAttended) agenda diikuti.\n"
                : "Daily Summary: \(rep.tasksCompleted) completed, \(rep.tasksCreated) created, \(rep.overdueTasks) overdue, \(rep.eventsAttended) event(s) attended.\n")
                + rep.insights.map { "• \($0)" }.joined(separator: "\n")
            return ([], summary, false)

        case .summarizeWeek:
            let rep = reportEngine.weeklyReport(containing: context.now, tasks: context.tasks, projects: context.projects, calendar: context.calendar, now: context.now, language: language)
            let rateText = rep.completionRate.map { "\(Int($0 * 100))%" } ?? (id ? "N/A (belum ada data)" : "N/A (no data)")
            let summary = (id
                ? "Ringkasan Mingguan: \(rep.tasksCompleted) tugas selesai, tingkat penyelesaian \(rateText), \(rep.outstandingTasks.count) tugas masih terbuka.\n"
                : "Weekly Summary: \(rep.tasksCompleted) tasks completed, completion rate \(rateText), \(rep.outstandingTasks.count) outstanding.\n")
                + rep.recommendedActions.map { "• \($0)" }.joined(separator: "\n")
            return ([], summary, false)

        case .summarizeMonth:
            let rep = reportEngine.monthlyReport(containing: context.now, tasks: context.tasks, projects: context.projects, journals: context.journals, calendar: context.calendar, language: language)
            let rateText = rep.completionRate.map { "\(Int($0 * 100))%" } ?? (id ? "N/A" : "N/A")
            let summary = (id
                ? "Ringkasan Bulanan: \(rep.totalTasksCompleted) tugas selesai (\(rateText)), \(rep.journalDaysLogged) hari jurnal.\n"
                : "Monthly Summary: \(rep.totalTasksCompleted) tasks completed (\(rateText)), \(rep.journalDaysLogged) journal day(s).\n")
                + rep.improvementSuggestions.map { "• \($0)" }.joined(separator: "\n")
            return ([], summary, false)

        case .searchNotes, .searchKnowledge, .summarizeDocument:
            if citations.isEmpty {
                return ([], id
                    ? "Saya tidak menemukan catatan atau dokumen terindeks yang cocok dengan permintaan Anda. Pastikan dokumen sudah diimpor dan berhasil diekstrak di Knowledge Library."
                    : "I didn't find any indexed notes or documents matching your query. Ensure the document is imported and successfully extracted in the Knowledge Library.", false)
            }
            let list = citations.map { c in
                "• \(c.formattedAttribution(language: language, calendar: context.calendar))\n  \(c.excerpt)"
            }.joined(separator: "\n")
            let header = id ? "Sumber yang ditemukan dari arsip Anda:\n" : "Sources found in your archive:\n"
            return ([], header + list, false)

        case .draftWriting:
            let kind = intent.slots.writingKind ?? .general
            let proposed = propose(
                tool: .createWritingDraft,
                params: ["kind": kind.rawValue, "prompt": message],
                context: context,
                humanTitle: id ? "Buat draf \(kind.title(.indonesian))" : "Create \(kind.title(.english)) draft"
            )
            let reply = id
                ? "Menyiapkan draf \(kind.title(.indonesian)) dengan gaya \(personality.resolvedMode.title(.indonesian)). Draf hanya disimpan secara lokal dan tidak pernah dikirim secara eksternal tanpa persetujuan Anda."
                : "Preparing a \(kind.title(.english)) draft in \(personality.resolvedMode.title(.english)) tone. Drafts are saved locally only and are never sent externally without your explicit approval."
            return ([proposed], reply, false)

        case .generalQuestion:
            if !citations.isEmpty {
                let list = citations.prefix(3).map { "• \($0.formattedAttribution(language: language, calendar: context.calendar)): \($0.excerpt)" }.joined(separator: "\n")
                let intro = id
                    ? "Berdasarkan arsip pribadi Anda yang relevan:\n"
                    : "Based on your relevant personal archive:\n"
                return ([], intro + list, false)
            }
            let fallback = id
                ? "Saya telah menerima pertanyaan Anda. Untuk penalaran mendalam, aktifkan Apple Foundation Models di perangkat yang mendukung atau hubungkan Cloud AI Backend di Settings → AI Configuration. Saat ini saya dapat langsung membantu tugas, jadwal, catatan, memori, perencanaan, dan pencarian dokumen lokal Anda."
                : "I received your question. For deep open-ended reasoning, enable Apple Foundation Models on a supported device or connect the Cloud AI Backend in Settings → AI Configuration. Right now I can directly help with your tasks, schedule, notes, memory, planning, and local document search."
            return ([], fallback, false)
        }
    }

    // MARK: Helpers

    private func propose(
        tool: ActionToolName,
        params: [String: String],
        policyContext: ActionPolicyContextSummary = ActionPolicyContextSummary(),
        context: OrchestratorContext,
        humanTitle: String
    ) -> ProposedAction {
        let req = ActionRequest(userID: context.userID, tool: tool, parameters: params, policyContext: policyContext, createdAt: context.now)
        let decision = autonomy.evaluate(context: req.toPolicyContext(), config: context.autonomyConfig)
        return ProposedAction(request: req, decision: decision, humanTitle: humanTitle)
    }

    private func matchRelevantMemories(query: String, from memories: [MemoryFactSnapshot]) -> [MemoryFactSnapshot] {
        let qTokens = Set(TextNormalizer.indexTokens(query))
        guard !qTokens.isEmpty else { return Array(memories.prefix(5)) }
        let scored = memories.map { mem -> (MemoryFactSnapshot, Int) in
            let mTokens = Set(TextNormalizer.indexTokens(mem.content))
            return (mem, qTokens.intersection(mTokens).count)
        }
        let hits = scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.map(\.0)
        return hits.isEmpty ? Array(memories.prefix(3)) : Array(hits.prefix(5))
    }

    private func matchTask(query: String, in tasks: [TaskSnapshot]) -> TaskSnapshot? {
        let q = TextNormalizer.normalize(query).trimmed
        if let exact = tasks.first(where: { TextNormalizer.normalize($0.title).contains(q) && !q.isEmpty }) { return exact }
        let qTokens = Set(TextNormalizer.indexTokens(query))
        guard !qTokens.isEmpty else { return nil }
        return tasks.max { a, b in
            let sa = Set(TextNormalizer.indexTokens(a.title)).intersection(qTokens).count
            let sb = Set(TextNormalizer.indexTokens(b.title)).intersection(qTokens).count
            return sa < sb
        }.flatMap { best in
            Set(TextNormalizer.indexTokens(best.title)).intersection(qTokens).isEmpty ? nil : best
        }
    }

    private func matchMemory(query: String, in memories: [MemoryFactSnapshot]) -> MemoryFactSnapshot? {
        let q = TextNormalizer.normalize(query).trimmed
        if let exact = memories.first(where: { TextNormalizer.normalize($0.content).contains(q) && !q.isEmpty }) { return exact }
        let qTokens = Set(TextNormalizer.indexTokens(query))
        guard !qTokens.isEmpty else { return nil }
        return memories.max { a, b in
            let sa = Set(TextNormalizer.indexTokens(a.content)).intersection(qTokens).count
            let sb = Set(TextNormalizer.indexTokens(b.content)).intersection(qTokens).count
            return sa < sb
        }.flatMap { best in
            Set(TextNormalizer.indexTokens(best.content)).intersection(qTokens).isEmpty ? nil : best
        }
    }

    private func eventsForDay(_ day: Date, context: OrchestratorContext) -> [EventSnapshot] {
        let span = context.calendar.dayInterval(for: day)
        return context.events.filter { $0.start < span.end && $0.end > span.start }.sorted { $0.start < $1.start }
    }

    private func clarificationQuestion(reason: RecognizedIntent.ClarificationReason, intent: RecognizedIntent, language: AppLanguage) -> String {
        let id = language == .indonesian
        switch reason {
        case .missingTitle:
            return id ? "Judul atau detail apa yang ingin Anda masukkan?" : "What title or details would you like me to use?"
        case .missingDate:
            return id ? "Untuk tanggal dan pukul berapa Anda ingin menjadwalkannya?" : "What date and time would you like to schedule this for?"
        case .ambiguousDate:
            return id ? "Keterangan waktunya masih bersifat perkiraan. Tanggal dan jam pasti mana yang Anda inginkan?" : "That timing is approximate. Which exact date and time would you prefer?"
        case .missingTarget:
            return id ? "Item mana yang Anda maksud? Mohon sebutkan judul atau kata kuncinya." : "Which specific item did you mean? Please share its title or keywords."
        case .missingContent:
            return id ? "Informasi apa yang ingin Anda simpan ke memori?" : "What information would you like me to remember?"
        }
    }

    private func formatDailyPlan(_ plan: DailyPlan, language: AppLanguage, calendar: Calendar) -> String {
        let id = language == .indonesian
        var parts: [String] = []
        let dateStr = formatDate(plan.date, hasTime: false, language: language, calendar: calendar)
        parts.append(id ? "Rencana Harian — \(dateStr):" : "Daily Plan — \(dateStr):")
        if plan.scheduledBlocks.isEmpty {
            parts.append(id ? "Belum ada agenda maupun tugas terbuka untuk dialokasikan." : "No events or open tasks to schedule yet.")
        } else {
            for b in plan.scheduledBlocks {
                let tag = b.isExistingEvent ? (id ? "[Agenda]" : "[Event]") : (id ? "[Fokus]" : "[Focus]")
                parts.append("• \(formatTime(b.interval.start, calendar: calendar))–\(formatTime(b.interval.end, calendar: calendar)) \(tag) \(b.title)")
            }
        }
        for w in plan.warnings { parts.append("⚠️ \(w)") }
        return parts.joined(separator: "\n")
    }

    private func formatDate(_ date: Date, hasTime: Bool, language: AppLanguage, calendar: Calendar) -> String {
        let df = DateFormatter()
        df.calendar = calendar
        df.locale = Locale(identifier: language.localeIdentifier)
        df.dateStyle = .medium
        df.timeStyle = hasTime ? .short : .none
        return df.string(from: date)
    }

    private func formatTime(_ date: Date, calendar: Calendar) -> String {
        let df = DateFormatter()
        df.calendar = calendar
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }

    private func buildLLMSystemPrompt(
        agent: SpecializedAgentKind,
        language: AppLanguage,
        personality: PersonalityProfile,
        memories: [MemoryFactSnapshot],
        citations: [RetrievedCitation],
        groundedFacts: String
    ) -> String {
        var lines = [
            "You are DAYNOTE AI acting via \(agent.rawValue).",
            "Language: \(language.displayName). Always reply in this language unless asked otherwise.",
            "Communication style: \(personality.systemDirectives)",
            "STRICT INTEGRITY RULES:",
            "1. Only reference tasks, schedules, projects, and documents provided in GROUNDED CONTEXT. Never fabricate schedules, citations, DOIs, or completed actions.",
            "2. Distinguish clearly between facts from user documents, reasoning, and recommendations.",
            "3. Never claim an action succeeded unless the tool execution engine returned succeeded.",
        ]
        if !memories.isEmpty {
            lines.append("AUTHORIZED PERSONAL MEMORIES:")
            for m in memories { lines.append("- [\(m.category.rawValue)] \(m.content)") }
        }
        if !citations.isEmpty {
            lines.append("RETRIEVED DOCUMENT/NOTE SOURCES (cite title & date):")
            for c in citations { lines.append("- \(c.formattedAttribution(language: language)): \(c.excerpt)") }
        }
        lines.append("GROUNDED FACTUAL SUMMARY:\n\(groundedFacts)")
        return lines.joined(separator: "\n")
    }
}
