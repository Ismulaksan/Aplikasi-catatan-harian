import Foundation
import DayNoteCore

/// JSON stdin/stdout bridge invoking the real compiled Swift `DayNoteCore` engines.
/// Used by the local runner so the live interactive preview executes genuine Swift
/// Date Parsing, Task Extraction, Multi-Agent Orchestration, Planning, Conflict Detection,
/// Balanced Autonomy Policy, and RAG Retrieval.

struct BridgeInput: Decodable {
    var command: String // "orchestrate" | "extract" | "plan"
    var userID: String?
    var displayName: String?
    var message: String?
    var text: String?
    var language: String?
    var personality: String?
    var routingMode: String?
    var autoExecuteLowRisk: Bool?
    var confirmMediumRisk: Bool?
    var autoMemoryWrites: Bool?
    var tasks: [TaskInput]?
    var events: [EventInput]?
    var projects: [ProjectInput]?
    var memories: [MemoryInput]?
    var chunks: [ChunkInput]?
}

struct TaskInput: Decodable {
    var id: String
    var title: String
    var priority: String
    var status: String
    var dueDate: String?
    var createdAt: String?
    var completedAt: String?
    var estimatedMinutes: Int?
}

struct EventInput: Decodable {
    var id: String
    var title: String
    var startDate: String
    var endDate: String
    var isMeeting: Bool?
    var location: String?
}

struct ProjectInput: Decodable {
    var id: String
    var name: String
    var deadline: String?
    var totalTasks: Int?
    var completedTasks: Int?
}

struct MemoryInput: Decodable {
    var id: String
    var content: String
    var category: String
    var sourceKind: String?
    var approvalStatus: String
    var sensitivity: String?
}

struct ChunkInput: Decodable {
    var id: String
    var sourceID: String
    var sourceType: String
    var sourceTitle: String
    var sourceDate: String
    var text: String
}

func parseISO(_ str: String?) -> Date? {
    guard let str, !str.isEmpty else { return nil }
    let f1 = ISO8601DateFormatter()
    f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f1.date(from: str) { return d }
    let f2 = ISO8601DateFormatter()
    f2.formatOptions = [.withInternetDateTime]
    if let d = f2.date(from: str) { return d }
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "yyyy-MM-dd'T'HH:mm"
    if let d = df.date(from: str) { return d }
    df.dateFormat = "yyyy-MM-dd"
    return df.date(from: str)
}

func run() {
    let rawData = FileHandle.standardInput.readDataToEndOfFile()
    guard let input = try? JSONDecoder().decode(BridgeInput.self, from: rawData) else {
        print(#"{"error":"Invalid JSON input"}"#)
        return
    }

    let cal = Calendar.current
    let now = Date()
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime]

    let taskSnaps: [TaskSnapshot] = (input.tasks ?? []).map { t in
        TaskSnapshot(
            id: UUID(uuidString: t.id) ?? UUID(),
            title: t.title,
            priority: TaskPriority(rawValue: t.priority) ?? .medium,
            status: TaskStatus(rawValue: t.status) ?? .notStarted,
            dueDate: parseISO(t.dueDate),
            hasDueTime: (t.dueDate?.contains("T") ?? false),
            estimatedMinutes: t.estimatedMinutes,
            createdAt: parseISO(t.createdAt) ?? now,
            completedAt: parseISO(t.completedAt)
        )
    }

    let eventSnaps: [EventSnapshot] = (input.events ?? []).compactMap { e in
        guard let s = parseISO(e.startDate), let en = parseISO(e.endDate) else { return nil }
        return EventSnapshot(id: e.id, title: e.title, start: s, end: en, location: e.location, isMeeting: e.isMeeting ?? false)
    }

    let projectSnaps: [ProjectSnapshot] = (input.projects ?? []).map { p in
        ProjectSnapshot(id: UUID(uuidString: p.id) ?? UUID(), name: p.name, deadline: parseISO(p.deadline), totalTasks: p.totalTasks ?? 0, completedTasks: p.completedTasks ?? 0)
    }

    let memSnaps: [MemoryFactSnapshot] = (input.memories ?? []).map { m in
        MemoryFactSnapshot(
            id: UUID(uuidString: m.id) ?? UUID(),
            content: m.content,
            category: MemoryCategory(rawValue: m.category) ?? .other,
            sourceKind: MemorySourceKind(rawValue: m.sourceKind ?? "") ?? .userStatement,
            approvalStatus: ApprovalStatus(rawValue: m.approvalStatus) ?? .pending,
            sensitivity: Sensitivity(rawValue: m.sensitivity ?? "") ?? .normal
        )
    }

    let chunkSnaps: [KnowledgeChunkSnapshot] = (input.chunks ?? []).map { c in
        KnowledgeChunkSnapshot(
            id: UUID(uuidString: c.id) ?? UUID(),
            sourceID: UUID(uuidString: c.sourceID) ?? UUID(),
            sourceType: KnowledgeChunkSnapshot.SourceType(rawValue: c.sourceType) ?? .note,
            sourceTitle: c.sourceTitle,
            sourceDate: parseISO(c.sourceDate) ?? now,
            text: c.text
        )
    }

    let lang = AppLanguage(rawValue: input.language ?? "id") ?? .indonesian
    var out: [String: Any] = [:]

    switch input.command {
    case "extract":
        let text = input.text ?? ""
        let extractor = TaskExtractor(calendar: cal, now: now)
        let items = extractor.extract(from: text)
        out["items"] = items.map { item -> [String: Any] in
            var dict: [String: Any] = [
                "id": item.id.uuidString,
                "kind": item.kind.rawValue,
                "title": item.title,
                "source_text": item.sourceText,
                "is_actionable": item.isActionable,
                "requires_date_confirmation": item.requiresDateConfirmation,
                "confidence": item.confidence,
            ]
            if let d = item.firmDate { dict["firm_date"] = iso.string(from: d) }
            if let s = item.suggestedDate { dict["suggested_date"] = iso.string(from: s) }
            if let p = item.priorityHint { dict["priority"] = p.rawValue }
            return dict
        }

    case "plan":
        let planner = PersonalPlanner()
        let daily = planner.buildDailyPlan(for: now, tasks: taskSnaps, events: eventSnaps, calendar: cal, now: now, language: lang)
        let proactive = ProactiveAssistantAnalyzer().analyze(
            tasks: taskSnaps,
            events: eventSnaps,
            noteTitlesAndBodies: chunkSnaps.map { ($0.sourceTitle, $0.text) },
            now: now,
            calendar: cal,
            language: lang
        )
        let conflicts = ScheduleConflictDetector().detectConflicts(in: eventSnaps)
        out["top_priorities"] = daily.topPriorities.map { p -> [String: Any] in
            ["task_id": p.task.id.uuidString, "title": p.task.title, "priority": p.task.priority.rawValue, "score": p.score, "rationale": p.rationale]
        }
        out["scheduled_blocks"] = daily.scheduledBlocks.map { b -> [String: Any] in
            ["title": b.title, "start": iso.string(from: b.interval.start), "end": iso.string(from: b.interval.end), "is_existing_event": b.isExistingEvent]
        }
        out["warnings"] = daily.warnings
        out["conflicts"] = conflicts.map { c -> [String: Any] in
            let slots = ScheduleConflictDetector().suggestRescheduleSlots(for: c.second, existingEvents: eventSnaps, calendar: cal, now: now, limit: 3)
            return [
                "first_id": c.first.id,
                "first_title": c.first.title,
                "second_id": c.second.id,
                "second_title": c.second.title,
                "suggested_slots": slots.map { ["start": iso.string(from: $0.interval.start), "end": iso.string(from: $0.interval.end)] },
            ]
        }
        out["proactive_suggestions"] = proactive.map { s -> [String: Any] in
            ["kind": s.kind.rawValue, "title": s.title, "detail": s.detail, "action": s.recommendedActionTitle]
        }

    default: // "orchestrate"
        let message = input.message ?? ""
        let autonomy = AutonomyConfiguration(
            autoExecuteLowRisk: input.autoExecuteLowRisk ?? true,
            autoExecuteAuthorizedMemoryWrites: input.autoMemoryWrites ?? false,
            confirmMediumRisk: input.confirmMediumRisk ?? true
        )
        let ctx = OrchestratorContext(
            userID: UUID(uuidString: input.userID ?? "") ?? UUID(),
            userDisplayName: input.displayName,
            now: now,
            calendar: cal,
            languagePreference: .automatic,
            defaultLanguage: lang,
            lastReplyLanguage: lang,
            personalityPreference: PersonalityMode(rawValue: input.personality ?? "adaptive") ?? .adaptive,
            autonomyConfig: autonomy,
            activeMemories: memSnaps,
            tasks: taskSnaps,
            events: eventSnaps,
            projects: projectSnaps,
            knowledgeChunks: chunkSnaps,
            networkAvailable: true,
            onDeviceModelAvailable: false,
            cloudConfiguredAndAuthorized: false,
            routingMode: PreferredRoutingMode(rawValue: input.routingMode ?? "hybridAuto") ?? .hybridAuto,
            cloudDataProcessingConsented: false
        )
        let plan = MultiAgentOrchestrator().orchestrate(message: message, context: ctx)
        out["reply"] = plan.groundedReply
        out["agent"] = plan.selectedAgent.rawValue
        out["intent"] = plan.intent.kind.rawValue
        out["reply_language"] = plan.replyLanguage.rawValue
        out["personality"] = plan.personality.resolvedMode.rawValue
        out["routing_target"] = plan.routing.target.rawValue
        out["routing_reason"] = plan.routing.reason
        out["needs_clarification"] = plan.needsClarification
        out["citations"] = plan.retrievedCitations.map { c -> [String: Any] in
            [
                "attribution": c.formattedAttribution(language: plan.replyLanguage, calendar: cal),
                "title": c.chunk.sourceTitle,
                "excerpt": c.excerpt,
                "score": c.score,
            ]
        }
        out["proposed_actions"] = plan.proposedActions.map { a -> [String: Any] in
            [
                "action_id": a.request.id.uuidString,
                "tool": a.request.tool.rawValue,
                "human_title": a.humanTitle,
                "parameters": a.request.parameters,
                "verdict": a.decision.verdict.rawValue,
                "risk": a.decision.effectiveRisk.rawValue,
                "reason": a.decision.reason,
            ]
        }
    }

    if let jsonData = try? JSONSerialization.data(withJSONObject: out, options: []),
       let jsonStr = String(data: jsonData, encoding: .utf8) {
        print(jsonStr)
    }
}

run()
