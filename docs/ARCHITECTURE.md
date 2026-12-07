# DAYNOTE AI — System Architecture

## 1. Architectural Pattern

**Native iOS + Local-First Data + Hybrid AI + Secure Cloud Backend**

The application separates responsibilities into six explicit layers:

| Layer | Location | Responsibilities |
|---|---|---|
| **Presentation** | `ios/DayNoteAI/Presentation/`, `DesignSystem/` | SwiftUI views for all 5 tabs & Settings, Hybrid Design tokens, AI Orb, Voice Waveform, Swift Charts |
| **Domain** | `ios/Packages/DayNoteCore/` | Pure Swift 6 platform-independent engines: Date Parsing, Automatic Task Extraction, Intent Recognition, Adaptive Language & Personality, Planning, Conflict Detection, Reporting, RAG BM25+Vector Retrieval |
| **Data** | `ios/DayNoteAI/Data/` | 21 SwiftData `@Model` entities, unified `DayNoteStore`, controlled `DocumentProcessor` (PDF/DOCX/TXT/MD/OCR), offline-first `SyncEngine` |
| **AI** | `ios/Packages/DayNoteCore/Agents/`, `ios/DayNoteAI/AI/`, `backend/app/ai/` | Multi-Agent Orchestrator (1 Main + 8 Specialized Agents), Hybrid Model Router, `FoundationModelsClient`, `ToolExecutionEngine`, Multi-provider Backend `ModelGateway` |
| **Integration** | `ios/DayNoteAI/Integrations/`, `Voice/`, `Intents/`, `DayNoteWidgets/` | EventKit (Calendar/Reminders), UserNotifications (64-limit aware), Speech + AVFoundation Voice Assistant, App Intents & Siri Shortcuts, WidgetKit |
| **Security** | `ios/DayNoteAI/Security/`, `backend/app/security.py` | Keychain Services, AES-256-GCM encryption, Explicit Consent Manager, Non-Bypassable Balanced Autonomy Guardrails, JWT Auth, Rate Limiting, RLS Isolation |

## 2. Multi-Agent Architecture

All 8 Specialized Agents operate over **one shared `OrchestratorContext` snapshot** sourced from `DayNoteStore`. No agent holds an unsynchronized memory copy.

```text
User Input (Text / Voice / Siri / Widget)
        │
        ▼
┌───────────────────────────────────────────┐
│  Main Personal Assistant Orchestrator     │
│  • LanguageResolver (ID / EN / Bilingual) │
│  • PersonalityEngine (Adaptive / 5 Modes) │
│  • IntentRecognizer + Clarification Gate  │
│  • Memory & RAG Retriever (Approved Only) │
└───────────────────┬───────────────────────┘
                    │ Routes to Specialized Agent
     ┌──────────────┼──────────────┬──────────────┐
     ▼              ▼              ▼              ▼
Executive      Task Mgmt       Memory         Research
Assistant      Agent           Agent          Agent
(Prioritize,   (Tasks,         (Consent,      (RAG Search,
Plan, Prep)    Reminders)      Dedup, Forget) Citations)
     ▼              ▼              ▼              ▼
Writing        Calendar        Journal        Insight
Agent          Agent           Agent          Agent
(Drafts,       (Agenda,        (Morning Plan, (Daily/Weekly/
Reports)       Conflicts)      Reflection)    Monthly KPIs)
                    │
                    ▼
┌───────────────────────────────────────────┐
│  Balanced Autonomy Policy Engine          │
│  • LOW RISK     → Auto-execute (if opted) │
│  • MEDIUM RISK  → User confirmation       │
│  • HIGH RISK    → ALWAYS explicit consent │
└───────────────────┬───────────────────────┘
                    │
                    ▼
┌───────────────────────────────────────────┐
│  Tool Execution Engine + AIActionLog      │
│  Pre-validate → Execute → Post-verify     │
└───────────────────────────────────────────┘
```

## 3. Hybrid AI Model Router Decision Tree

Evaluates privacy, network state, device capability, token budget, and consent in strict priority order:

1. **Local-Only Mode or Sensitive Content Detected** → Strictly stays on-device (`Apple Foundation Models` if available and within token limit, else `Local Deterministic Engine`). Never transmitted to cloud.
2. **Complex Reasoning / Long Context + Online + Consented + Authenticated** → `Cloud AI Backend` (with automatic transparent fallback to `Apple Foundation Models` → `Local Deterministic Engine` on network/provider failure).
3. **Light / Moderate Requests** → Prefers fast, private `Apple Foundation Models` on-device first, falling back cleanly when unavailable.

## 4. Offline-First & Conflict Preservation

- Notes, tasks, checklists, projects, internal calendar events, local reminders, journals, and local memory work **100% offline**.
- Mutations enqueue a `PendingSyncOperation` on disk when cloud sync is enabled.
- On `HTTP 409` sync conflict or network failure, `SyncEngine` transitions to `.conflictPreserved` / `.failed` and **never deletes or silently overwrites** existing local data.
