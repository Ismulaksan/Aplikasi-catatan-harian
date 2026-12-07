# DAYNOTE AI — Database Schema Specification

All **21 entities** are implemented identically across:
- **iOS Local Store**: SwiftData (`ios/DayNoteAI/Data/Models/*.swift`)
- **Cloud Backend**: PostgreSQL 16 + `pgvector` (`backend/migrations/001_initial_schema.sql`)

## Complete 21-Entity Inventory

| # | Entity | SwiftData Model | PostgreSQL Table | Key Relationships & Notes |
|---|---|---|---|---|
| 1 | Users | `UserAccount` | `users` | Root UUID identity, Sign in with Apple identifier, guest/cloud state |
| 2 | UserProfiles | `UserProfile` | `user_profiles` | 1:1 with User; role, goals, work hours & break preferences |
| 3 | UserPreferences | `UserPreference` | `user_preferences` | 1:1 with User; theme, personality, language, routing mode, cloud AI consent, voice speed |
| 4 | AutonomyRules | `AutonomyRule` | `autonomy_rules` | 1:1 with User; allowed scopes, low/medium toggles; `require_approval_for_high_risk` DB CHECK constrained to `TRUE` |
| 5 | Notes | `NoteRecord` | `notes` | Linked optionally to Project; markdown, checklist JSON, folder, tags, pin, revision history JSON |
| 6 | JournalEntries | `JournalEntry` | `journal_entries` | Unique per `(user_id, entry_date)`; Morning Planning, Evening Reflection, optional Mood (1–5) & Gratitude |
| 7 | Tasks | `TaskItem` | `tasks` | Priority, status, start/due dates, recurrence JSON, dependency UUID list, source note FK, sort order |
| 8 | Subtasks | `SubtaskItem` | `subtasks` | Cascade-deleted child of `TaskItem` |
| 9 | Projects | `ProjectRecord` | `projects` | Objective, decisions log, follow-ups log, deadline; tracks dynamic task completion progress |
| 10 | Reminders | `ReminderRecord` | `reminders` | Linked to Task/Note/Event, offset minutes, notification identifier for `UNUserNotificationCenter` |
| 11 | CalendarReferences | `CalendarReference` | `calendar_references` | Internal agenda + references to external EventKit/Google events, meeting flag, project/note links |
| 12 | Conversations | `ConversationRecord` | `conversations` | Tracks active resolved language & personality; owns `MessageRecord`s via cascade delete |
| 13 | Messages | `MessageRecord` | `messages` | User/assistant/system messages, specialized agent used, inference target, citation attribution, action ID |
| 14 | MemoryFacts | `MemoryFact` | `memory_facts` | Content, category, source kind, confidence, approval status (`pending`/`approved`/`rejected`), sensitivity, expiry |
| 15 | MemorySources | `MemorySource` | `memory_sources` | Provenance links (`reference_id`, `reference_title`, `excerpt`) cascade-deleted with parent `MemoryFact` |
| 16 | Documents | `DocumentRecord` | `documents` | Imported PDF/DOCX/TXT/MD/Image metadata, processing status (`imported`/`extracting`/`indexed`/`failed`/`unsupported`), extracted text |
| 17 | Attachments | `AttachmentRecord` | `attachments` | Encrypted-at-rest local file pointers linked to Notes, Tasks, or Documents |
| 18 | KnowledgeChunks | `KnowledgeChunk` | `knowledge_chunks` | Chunked RAG index with `vector(1536)` + HNSW cosine index in PostgreSQL and BM25+cosine support on iOS |
| 19 | AIActionLogs | `AIActionLog` | `ai_action_logs` | Full audit trail: `action_id`, `user_id`, `tool_name`, `authorization_scope`, `risk_level`, `execution_status`, parameters JSON, result summary |
| 20 | Integrations | `IntegrationConnection` | `integrations` | Per-provider status (`connected`, `notConnected`, `permissionDenied`, `pendingConfiguration`, `syncError`), sync timestamp, permissions |
| 21 | NotificationPreferences | `NotificationPreference` | `notification_preferences` | Independent toggles & times for Morning Briefing, Deadlines, Task Reminders, Evening Review, Weekly Summary, Smart Suggestions |

## Isolation, Deletion & Sync Guarantees

1. **UUID Primary Keys**: Every entity uses RFC 4122 UUIDs so records created offline merge cleanly without primary-key collisions.
2. **Multi-Tenant Isolation**: Every user-owned table carries `user_id NOT NULL` and enforces PostgreSQL Row-Level Security (`CREATE POLICY user_isolation_...`) plus application-level ownership checks.
3. **Consistent Deletion Propagation**: Deleting a `MemoryFact`, `NoteRecord`, or `DocumentRecord` atomically purges all matching rows in `knowledge_chunks`, removes any local imported file, and queues a cloud deletion tombstone when sync is enabled.
