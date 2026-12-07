# DAYNOTE AI — Deployment & App Store Preparation Guide

## 1. Xcode Project Setup & Signing

1. Open `ios/DayNoteAI.xcodeproj` in **Xcode 16+** (or regenerate anytime from `ios/project.yml` / `python3 scripts/generate_xcodeproj.py`).
2. Select the **DayNoteAI** project → **Signing & Capabilities**:
   - Set your **Apple Developer Team** on `DayNoteAI`, `DayNoteWidgets`, `DayNoteAITests`, and `DayNoteAIUITests`.
   - Replace `ai.daynote.app` and `ai.daynote.app.widgets` with your registered Bundle IDs if publishing under your own organization prefix.
   - Verify **App Groups** (`group.ai.daynote.shared`) is active on both `DayNoteAI` and `DayNoteWidgets` so widgets and Siri App Intents read the same SwiftData container.
   - Optional: Enable **iCloud (CloudKit)** and **Sign in with Apple** capabilities when deploying cloud sync.
3. Add a 1024×1024 App Icon PNG into `ios/DayNoteAI/Resources/Assets.xcassets/AppIcon.appiconset/`.

## 2. Backend Production Deployment

### Docker Compose (Staging / Self-Hosted)
```bash
cd backend
cp .env.example .env
# Generate a strong JWT secret:
openssl rand -hex 32
# Set DAYNOTE_ENV=production, DAYNOTE_JWT_SECRET, POSTGRES_PASSWORD, and AI provider keys in .env
docker compose up -d --build
curl http://localhost:8000/health
```

### Managed Cloud Deployment (Cloud Run / Fly.io / ECS / Kubernetes)
- Place the FastAPI container behind a TLS-terminating reverse proxy (HTTPS 1.2/1.3 required by iOS App Transport Security).
- Provision managed PostgreSQL 16 with `pgvector` enabled and apply `backend/migrations/001_initial_schema.sql`.
- Set `app.current_user_id` per database transaction/connection to activate PostgreSQL Row-Level Security policies.
- Configure structured logging & health probe on `GET /health`.

## 3. App Store Connect Readiness Checklist

- **Privacy Manifest**: `ios/DayNoteAI/App/PrivacyInfo.xcprivacy` is bundled with accurate Required Reason API declarations (`UserDefaults` CA92.1 / 1C8F.1, `FileTimestamp` C617.1) and `NSPrivacyTracking = false`.
- **Purpose Strings**: All runtime usage descriptions (`Microphone`, `Speech Recognition`, `Calendars`, `Reminders`, `Contacts`) are declared in `ios/DayNoteAI/App/Info.plist`.
- **Account & Data Deletion (Guideline 5.1.1(v))**: Implemented natively in **Settings → Data Management → Delete All Local Account Data** (purges SwiftData, search chunks, imported documents, and Keychain tokens).
- **AI Transparency & Safety**:
  - Cloud AI processing is **opt-in** with explicit consent toggle.
  - High-risk/external actions display an explicit confirmation card before execution.
  - Sample data is clearly prefixed `[Sample]` and loaded only on explicit user action in Settings.
- **Accessibility**: Supports Dynamic Type (SF Pro), Dark/Light/System themes, Reduce Motion (`AIOrbView` & `AudioWaveformView`), and VoiceOver labels across tabs and interactive elements.

## 4. Acceptance Criteria Traceability Matrix (AC-01 – AC-20)

| ID | Criterion | Verification Evidence |
|---|---|---|
| AC-01 | User communicates with AI | `AssistantHomeView` + `AssistantCoordinator` + `MultiAgentOrchestrator` |
| AC-02 | AI adapts communication style | `PersonalityEngine` (Adaptive + 5 modes) — verified by `DayNoteCoreTests` |
| AC-03 | AI uses authorized memory only | `MemoryPolicyEngine` + `MultiAgentOrchestrator` (`isActive(at:)`) — verified by unit & backend tests |
| AC-04 | AI understands relevant context | `OrchestratorContext` loads live tasks, events, projects, memories & RAG chunks |
| AC-05 | User creates Smart Notes | `SmartNoteEditorSheet` + `DayNoteStore.createNote` + history & indexing |
| AC-06 | AI extracts tasks from notes | `TaskExtractor` + `AutomaticTaskExtractionSheet` — verified on SPI prompt example |
| AC-07 | AI creates tasks | `ToolExecutionEngine` (`.createTask`) + `CreateTaskIntent` |
| AC-08 | AI creates reminders | `ToolExecutionEngine` (`.createReminder`) + `NotificationService` (budget-aware) |
| AC-09 | AI builds schedules/agendas | `PersonalPlanner` (Daily/Weekly/Monthly) + `ScheduleConflictDetector` |
| AC-10 | AI summarizes activities | `ProductivityReportEngine` (Daily/Weekly/Monthly) + `SummarizeMyDayIntent` |
| AC-11 | AI reads available documents | `DocumentProcessor` (PDF/DOCX/TXT/MD/OCR) + `KnowledgeRetriever` with source citations |
| AC-12 | AI executes with proper authorization | `AutonomyPolicyEngine` + `ActionApprovalCard` + `AIActionLog` — verified in iOS & backend tests |
| AC-13 | Siri invokes DayNote shortcuts | 9 `AppIntent`s + `DayNoteShortcutsProvider` + `DayNoteTaskEntity` |
| AC-14 | Two-way Voice Assistant | `VoiceAssistantService` (`Speech` + `AVAudioEngine` VAD + `AVSpeechSynthesizer`) + `VoiceConversationSheet` |
| AC-15 | Offline core access | Local-first SwiftData + `SyncEngine` offline queue + `LocalDeterministic` fallback |
| AC-16 | User controls memory | `MemoryHubView` (Approve/Reject/Edit/Delete cascading to `KnowledgeChunk`) |
| AC-17 | User controls autonomy | `SettingsView` Balanced Autonomy controls + locked High-Risk safety boundary |
| AC-18 | Secure synchronization | `SyncEngine` + TLS `BackendAPIClient` + Keychain JWT + conflict preservation |
| AC-19 | All navigation & buttons work | All 5 tabs, toolbars, sheets, editors & Settings wired to real store/service actions |
| AC-20 | Passes security & functional tests | Verified via `bash scripts/verify_all.sh` |
