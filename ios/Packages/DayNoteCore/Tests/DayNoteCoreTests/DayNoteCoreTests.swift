import Foundation
import Testing
@testable import DayNoteCore

/// Fixed reference clock: Monday, 7 December 2026, 09:00 WIB (Asia/Jakarta).
func makeTestCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .current
    cal.firstWeekday = 2 // Monday
    return cal
}

func makeDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0, cal: Calendar = makeTestCalendar()) -> Date {
    cal.date(from: DateComponents(calendar: cal, timeZone: cal.timeZone, year: y, month: m, day: d, hour: h, minute: min))!
}

// MARK: - 1. Natural Date Parsing (ID + EN, Relative, Ambiguous)

@Suite("Natural Date Parsing")
struct NaturalDateParserTests {
    let cal = makeTestCalendar()
    var now: Date { makeDate(2026, 12, 7, 9, 0, cal: cal) } // Monday Dec 7, 2026

    @Test func parsesIndonesianRelativeDatesAndClock() {
        let parser = NaturalDateParser(calendar: cal, now: now)

        let tomorrow = parser.parse("Besok pukul 09.00 rapat tim")
        #expect(tomorrow != nil)
        #expect(tomorrow?.hasTime == true)
        #expect(tomorrow?.precision == .exactTime)
        #expect(tomorrow?.needsConfirmation == false)
        #expect(cal.component(.day, from: tomorrow!.date!) == 8)
        #expect(cal.component(.hour, from: tomorrow!.date!) == 9)

        let lusa = parser.parse("Kirim dokumen lusa")
        #expect(cal.component(.day, from: lusa!.date!) == 9)

        let nextMonday = parser.parse("Rapat Senin depan")
        #expect(cal.component(.day, from: nextMonday!.date!) == 14)

        let fridayDeadline = parser.parse("Kirim revisi artikel sebelum Jumat")
        #expect(fridayDeadline?.isDeadline == true)
        #expect(cal.component(.day, from: fridayDeadline!.date!) == 11)
    }

    @Test func flagsApproximateAndRelativeToEventDatesForConfirmation() {
        let parser = NaturalDateParser(calendar: cal, now: now)

        let weekend = parser.parse("Bersihkan arsip akhir minggu")
        #expect(weekend?.precision == .range)
        #expect(weekend?.needsConfirmation == true)

        let nextMonth = parser.parse("Evaluasi anggaran bulan depan")
        #expect(nextMonth?.precision == .month)
        #expect(nextMonth?.needsConfirmation == true)

        let beforeMeeting = parser.parse("Siapkan slide sebelum rapat")
        #expect(beforeMeeting?.precision == .relativeToEvent)
        #expect(beforeMeeting?.anchorEvent == "rapat")
        #expect(beforeMeeting?.needsConfirmation == true)
    }

    @Test func rejectsInvalidCalendarDatesSafely() {
        let parser = NaturalDateParser(calendar: cal, now: now)
        #expect(parser.parse("2026-02-31 tugas fiktif") == nil)
    }
}

// MARK: - 2. Automatic Task Extraction (Spec §9.1)

@Suite("Automatic Task Extraction")
struct TaskExtractorTests {
    let cal = makeTestCalendar()
    var now: Date { makeDate(2026, 12, 7, 9, 0, cal: cal) }

    @Test func extractsPromptSpecificationExampleAccurately() {
        let extractor = TaskExtractor(calendar: cal, now: now)
        let input = "Besok saya harus menyelesaikan laporan SPI, menghubungi bagian keuangan, dan mengirim revisi artikel sebelum Jumat."
        let items = extractor.extractActionable(from: input)

        #expect(items.count == 3)
        #expect(items[0].title.lowercased().contains("laporan spi"))
        #expect(cal.component(.day, from: items[0].firmDate!) == 8)

        #expect(items[1].title.lowercased().contains("bagian keuangan"))
        #expect(cal.component(.day, from: items[1].firmDate!) == 8)

        #expect(items[2].title.lowercased().contains("revisi artikel"))
        #expect(items[2].dateExpression?.isDeadline == true)
        #expect(cal.component(.day, from: items[2].firmDate!) == 11)
    }

    @Test func distinguishesIdeasFollowUpsAgendaAndNeverSetsFirmDateWhenVague() {
        let extractor = TaskExtractor(calendar: cal, now: now)
        let note = """
        Ide: buat ringkasan visual untuk laporan tahunan.
        Follow up hasil audit ke divisi keuangan bulan depan.
        Ada rapat koordinasi dengan tim produk besok pukul 14.00.
        Nomor rekening kantor: 123456.
        """
        let items = extractor.extract(from: note)
        #expect(items.contains { $0.kind == .idea })
        #expect(items.contains { $0.kind == .followUp && $0.firmDate == nil && $0.requiresDateConfirmation })
        #expect(items.contains { $0.kind == .agenda && $0.hasTime })
        #expect(items.contains { $0.kind == .information })
    }
}

// MARK: - 3. Adaptive Language & Personality

@Suite("Adaptive Language & Personality")
struct LanguageAndPersonalityTests {
    @Test func detectsLanguageAndHandlesExplicitSwitch() {
        let resolver = LanguageResolver()
        #expect(resolver.resolve(preference: .automatic, message: "Tolong atur pekerjaan saya untuk besok", lastReplyLanguage: nil, defaultLanguage: .english) == .indonesian)
        #expect(resolver.resolve(preference: .automatic, message: "Please summarize my tasks for this week", lastReplyLanguage: .indonesian, defaultLanguage: .indonesian) == .english)
        #expect(resolver.resolve(preference: .automatic, message: "Tolong jawab dalam bahasa Inggris", lastReplyLanguage: .indonesian, defaultLanguage: .indonesian) == .english)
    }

    @Test func adaptsPersonalityByContextAndRespectsManualOverride() {
        let engine = PersonalityEngine()
        let research = engine.resolve(preference: .adaptive, intent: .generalQuestion, message: "Bantu susun metodologi penelitian tesis saya", language: .indonesian)
        #expect(research.resolvedMode == .academic)

        let reminder = engine.resolve(preference: .adaptive, intent: .createReminder, message: "Ingatkan saya besok jam 8", language: .indonesian)
        #expect(reminder.resolvedMode == .concise)

        let manual = engine.resolve(preference: .professional, intent: .greeting, message: "Halo", language: .indonesian)
        #expect(manual.resolvedMode == .professional)
    }
}

// MARK: - 4. Balanced Autonomy & Non-Bypassable Safety Guardrails (Spec §8.1 & §26)

@Suite("Balanced Autonomy Policy")
struct AutonomyPolicyTests {
    let policy = AutonomyPolicyEngine()

    @Test func autoExecutesLowRiskAndGatesMediumAndHighRisk() {
        let config = AutonomyConfiguration()

        let low = policy.evaluate(context: ActionPolicyContext(tool: .createNote), config: config)
        #expect(low.verdict == .autoExecute)
        #expect(low.effectiveRisk == .low)

        let medium = policy.evaluate(context: ActionPolicyContext(tool: .rescheduleCalendarEvent), config: config)
        #expect(medium.verdict == .requireConfirmation)
        #expect(medium.effectiveRisk == .medium)

        let high = policy.evaluate(context: ActionPolicyContext(tool: .sendEmail, aiRequestedBypass: true), config: config)
        #expect(high.verdict == .requireConfirmation)
        #expect(high.effectiveRisk == .high)
        #expect(high.requiresExplicitConsent == true)
    }

    @Test func sensitiveMemoryAndExternalCalendarAreAlwaysHighRisk() {
        var permissive = AutonomyConfiguration(autoExecuteLowRisk: true, autoExecuteAuthorizedMemoryWrites: true, confirmMediumRisk: false)
        permissive.allowedScopes.insert("external.email")

        let sensitiveMem = policy.evaluate(
            context: ActionPolicyContext(tool: .saveMemoryFact, isSensitiveMemory: true, userExplicitlyRequestedMemorySave: true, aiRequestedBypass: true),
            config: permissive
        )
        #expect(sensitiveMem.verdict == .requireConfirmation)
        #expect(sensitiveMem.effectiveRisk == .high)

        let externalMutation = policy.evaluate(
            context: ActionPolicyContext(tool: .createCalendarEvent, touchesExternalService: true, aiRequestedBypass: true),
            config: permissive
        )
        #expect(externalMutation.verdict == .requireConfirmation)
        #expect(externalMutation.effectiveRisk == .high)
    }

    @Test func respectsDisabledAuthorizationScope() {
        var restricted = AutonomyConfiguration()
        restricted.allowedScopes.remove("tasks")
        let decision = policy.evaluate(context: ActionPolicyContext(tool: .createTask), config: restricted)
        #expect(decision.verdict == .denyScopeDisabled)
    }
}

// MARK: - 5. Hybrid AI Model Router (Spec §23.3)

@Suite("Hybrid Model Router")
struct HybridRouterTests {
    let router = HybridModelRouter()

    @Test func keepsSensitiveAndLocalOnlyRequestsOffCloud() {
        let sensitive = router.route(RoutingRequest(
            intent: .generalQuestion,
            complexity: .complex,
            estimatedTokens: 1_200,
            containsSensitiveData: true,
            networkAvailable: true,
            onDeviceModelAvailable: true,
            cloudConfiguredAndAuthorized: true,
            userMode: .cloudPreferred,
            cloudDataProcessingConsented: true
        ))
        #expect(sensitive.target == .onDeviceFoundationModel)
        #expect(sensitive.privacyProtectedLocally == true)

        let offline = router.route(RoutingRequest(
            intent: .planWeek,
            complexity: .complex,
            estimatedTokens: 1_500,
            networkAvailable: false,
            onDeviceModelAvailable: false,
            cloudConfiguredAndAuthorized: true,
            userMode: .hybridAuto,
            cloudDataProcessingConsented: true
        ))
        #expect(offline.target == .localDeterministic)
        #expect(offline.isDegradedOffline == true)
    }

    @Test func routesComplexConsentedTasksToCloudWhenOnline() {
        let cloud = router.route(RoutingRequest(
            intent: .draftWriting,
            complexity: .complex,
            estimatedTokens: 2_500,
            networkAvailable: true,
            onDeviceModelAvailable: true,
            cloudConfiguredAndAuthorized: true,
            userMode: .hybridAuto,
            cloudDataProcessingConsented: true
        ))
        #expect(cloud.target == .cloudAI)
        #expect(cloud.fallbackTarget == .onDeviceFoundationModel)
    }
}

// MARK: - 6. Memory Policy & RAG Retrieval (Spec §6 & §14)

@Suite("Personal Memory & Knowledge RAG")
struct MemoryAndRAGTests {
    let cal = makeTestCalendar()

    @Test func detectsSensitivityPreventsAssumptionsAndDeduplicates() {
        let engine = MemoryPolicyEngine()
        #expect(engine.classifySensitivity("Nomor KTP saya 3201234567890001") == .highlySensitive)
        #expect(engine.classifySensitivity("Saya suka bekerja pagi hari pukul 08.00") == .normal)

        // Inferred memories must never start approved
        #expect(engine.initialApprovalStatus(source: .inferred, sensitivity: .normal, autoApproveExplicitNonSensitive: true) == .pending)
        // Sensitive memories must always start pending
        #expect(engine.initialApprovalStatus(source: .userStatement, sensitivity: .sensitive, autoApproveExplicitNonSensitive: true) == .pending)

        let existing = [MemoryFactSnapshot(content: "Saya lebih fokus bekerja di pagi hari pukul 08.00", category: .routine, sourceKind: .userStatement, approvalStatus: .approved)]
        let dup = engine.findDuplicate(candidate: "Saya lebih fokus bekerja pagi hari pukul 08.00", existing: existing)
        #expect(dup != nil)
    }

    @Test func retrievesAttributedCitationsWithHybridBM25AndVector() {
        let retriever = KnowledgeRetriever()
        let docDate = makeDate(2026, 12, 1, 10, 0, cal: cal)
        let chunks = retriever.chunkText(
            "Rapat SPI Kuartal IV membahas evaluasi pengendalian internal dan jadwal audit divisi keuangan.\n\nKeputusan utama: laporan akhir diserahkan paling lambat Jumat.",
            sourceID: UUID(),
            sourceType: .document,
            sourceTitle: "Notulen Rapat SPI Q4",
            sourceDate: docDate,
            category: .meeting
        )
        #expect(!chunks.isEmpty)

        let hits = retriever.search(query: "hasil rapat SPI audit keuangan", in: chunks, limit: 3)
        #expect(!hits.isEmpty)
        let attribution = hits[0].formattedAttribution(language: .indonesian, calendar: cal)
        #expect(attribution.contains("Notulen Rapat SPI Q4"))
    }
}

// MARK: - 7. Planning, Conflicts, Reports & Multi-Agent Orchestrator

@Suite("Planning, Conflicts, Reports & Orchestrator")
struct PlanningAndOrchestrationTests {
    let cal = makeTestCalendar()
    var now: Date { makeDate(2026, 12, 7, 9, 0, cal: cal) }

    @Test func detectsCalendarConflictsAndFindsFreeAlternativeSlots() {
        let detector = ScheduleConflictDetector()
        let e1 = EventSnapshot(id: "e1", title: "Rapat Direksi", start: makeDate(2026, 12, 8, 10, 0, cal: cal), end: makeDate(2026, 12, 8, 11, 30, cal: cal), isMeeting: true)
        let e2 = EventSnapshot(id: "e2", title: "Review Audit", start: makeDate(2026, 12, 8, 11, 0, cal: cal), end: makeDate(2026, 12, 8, 12, 0, cal: cal), isMeeting: true)

        let conflicts = detector.detectConflicts(in: [e1, e2])
        #expect(conflicts.count == 1)

        let suggestions = detector.suggestRescheduleSlots(for: e2, existingEvents: [e1, e2], calendar: cal, now: now)
        #expect(!suggestions.isEmpty)
        // None of the suggested slots may overlap e1 (zero-duration boundary touching is allowed).
        for slot in suggestions {
            let overlapSeconds = slot.interval.intersection(with: e1.interval)?.duration ?? 0
            #expect(overlapSeconds == 0)
        }
    }

    @Test func buildsDailyWeeklyMonthlyPlansAndProactiveSuggestions() {
        let planner = PersonalPlanner()
        let t1 = TaskSnapshot(title: "Laporan SPI", priority: .urgent, status: .notStarted, dueDate: makeDate(2026, 12, 7, 16, 0, cal: cal), hasDueTime: true, estimatedMinutes: 60)
        let t2 = TaskSnapshot(title: "Kirim revisi", priority: .high, status: .notStarted, dueDate: makeDate(2026, 12, 6, 17, 0, cal: cal), hasDueTime: true, estimatedMinutes: 30)
        let meeting = EventSnapshot(id: "m1", title: "Rapat Strategi Q1", start: makeDate(2026, 12, 7, 14, 0, cal: cal), end: makeDate(2026, 12, 7, 15, 0, cal: cal), isMeeting: true)

        let daily = planner.buildDailyPlan(for: now, tasks: [t1, t2], events: [meeting], calendar: cal, now: now, language: .indonesian)
        #expect(!daily.scheduledBlocks.isEmpty)
        #expect(daily.topPriorities.count == 2)
        // Urgent due-today (145) ranks above high overdue (135); both appear in top priorities.
        #expect(daily.topPriorities.first?.task.id == t1.id)

        let weekly = planner.buildWeeklyPlan(containing: now, tasks: [t1, t2], events: [meeting], calendar: cal, now: now, language: .indonesian)
        #expect(weekly.dailyPlans.count == 7)
        #expect(weekly.overdueCount == 1)

        let proactive = ProactiveAssistantAnalyzer().analyze(tasks: [t1, t2], events: [meeting], noteTitlesAndBodies: [], now: now, calendar: cal, language: .indonesian)
        #expect(proactive.contains { $0.kind == .overdueFollowUp })
        #expect(proactive.contains { $0.kind == .unpreparedMeeting })

        let rule = RecurrenceRule(frequency: .weekdays)
        let friday = makeDate(2026, 12, 11, 9, 0, cal: cal)
        let nextWeekday = rule.nextOccurrence(after: friday, calendar: cal)
        #expect(cal.component(.day, from: nextWeekday!) == 14) // Skips weekend to Monday
    }

    @Test func reportsRemainHonestWhenNoDataExists() {
        let engine = ProductivityReportEngine()
        let daily = engine.dailyReport(for: now, tasks: [], events: [], calendar: cal, now: now, language: .indonesian)
        #expect(daily.hasSufficientData == false)
        #expect(daily.tasksCompleted == 0)

        let weekly = engine.weeklyReport(containing: now, tasks: [], projects: [], calendar: cal, now: now, language: .indonesian)
        #expect(weekly.hasSufficientData == false)
        #expect(weekly.completionRate == nil)
    }

    @Test func orchestratorHandlesAmbiguityHighRiskAndMemoryIsolation() {
        let orchestrator = MultiAgentOrchestrator()
        let userID = UUID()
        let unapproved = MemoryFactSnapshot(content: "Rahasia yang belum disetujui", category: .profile, sourceKind: .inferred, approvalStatus: .pending)
        let approved = MemoryFactSnapshot(content: "Saya bekerja sebagai auditor internal", category: .profile, sourceKind: .userStatement, approvalStatus: .approved)

        let ctx = OrchestratorContext(
            userID: userID,
            userDisplayName: "Raka",
            now: now,
            calendar: cal,
            activeMemories: [unapproved, approved],
            tasks: [
                TaskSnapshot(title: "Selesaikan laporan SPI", priority: .urgent, status: .inProgress, dueDate: makeDate(2026, 12, 8, 17, 0, cal: cal), hasDueTime: true),
            ]
        )

        // 1. Ambiguous reminder (missing date) -> asks clarification instead of inventing a time
        let ambig = orchestrator.orchestrate(message: "Ingatkan saya hubungi keuangan", context: ctx)
        #expect(ambig.needsClarification == true)
        #expect(ambig.proposedActions.isEmpty)

        // 2. Unapproved memory is NEVER surfaced to the model or user recall
        let recall = orchestrator.orchestrate(message: "Apa yang kamu ingat tentang saya?", context: ctx)
        #expect(recall.selectedAgent == .memory)
        #expect(recall.groundedReply.contains("auditor internal"))
        #expect(!recall.groundedReply.contains("belum disetujui"))

        // 3. Forget memory -> HIGH RISK requires explicit user confirmation
        let forget = orchestrator.orchestrate(message: "Lupakan pekerjaan auditor internal", context: ctx)
        #expect(forget.proposedActions.count == 1)
        #expect(forget.proposedActions[0].decision.verdict == .requireConfirmation)
        #expect(forget.proposedActions[0].decision.effectiveRisk == .high)

        // 4. Prioritize uses actual database tasks (no hallucination)
        let prio = orchestrator.orchestrate(message: "Analisis pekerjaan apa yang paling membutuhkan perhatian", context: ctx)
        #expect(prio.selectedAgent == .executiveAssistant)
        #expect(prio.groundedReply.contains("Selesaikan laporan SPI"))
    }
}
