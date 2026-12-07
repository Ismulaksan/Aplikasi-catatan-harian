# DAYNOTE AI — External Integrations & Configuration Checklist

Per Section 32 (#18 & #20), this document transparently inventories every API key, developer account capability, iOS permission, and pending third-party integration. **No unconfigured service is simulated as connected.**

## 1. Apple Ecosystem Capabilities & Permissions

| Capability / Permission | Status | Required Setup |
|---|---|---|
| **Local Storage (SwiftData)** | Ready Out-of-Box | Works 100% offline without external setup |
| **Apple Foundation Models** | Conditional On-Device | Requires iOS 26+ on Apple Intelligence–eligible hardware with Apple Intelligence enabled; transparently falls back otherwise |
| **Siri & App Shortcuts (`AppIntents`)** | Ready Out-of-Box | Bundled via `DayNoteShortcutsProvider` (9 shortcuts + Action Button support) |
| **WidgetKit Home Screen Widgets** | Ready Out-of-Box | Configure App Group `group.ai.daynote.shared` under your Apple Developer Team for both targets |
| **Apple Calendar (`EventKit`)** | Runtime Permission | Requests `NSCalendarsFullAccessUsageDescription` when user taps **Connect** |
| **Apple Reminders (`EventKit`)** | Runtime Permission | Requests `NSRemindersFullAccessUsageDescription` when user taps **Connect** |
| **Local Reminders (`UserNotifications`)** | Runtime Permission | Requests alert/sound/badge authorization in Settings → Notifications |
| **Voice Assistant (`Speech` + `AVFoundation`)** | Runtime Permission | Requests Microphone + Speech Recognition permission; checks `id-ID` / `en-US` locale availability at runtime |
| **iCloud / CloudKit Sync** | Pending Capability Setup | Enable iCloud + CloudKit container `iCloud.ai.daynote.app` in Xcode Signing & Capabilities, then switch `cloudKitDatabase` in `DayNoteStore.makeSharedModelContainer` from `.none` to `.private("iCloud.ai.daynote.app")` |
| **Sign in with Apple** | Pending Capability Setup | Enable `Sign in with Apple` capability in Apple Developer Portal & verify identity tokens on `/api/v1/auth/sign-in` |
| **Apple Contacts** | Pending Opt-In | `NSContactsUsageDescription` declared; implement Contacts lookup only when user enables the toggle |

## 2. Cloud Backend & AI Model Providers

| Variable (`backend/.env`) | Required For | Notes |
|---|---|---|
| `DAYNOTE_JWT_SECRET` | Production Auth | Required (≥32 random bytes) when `DAYNOTE_ENV=production` |
| `DATABASE_URL` | PostgreSQL + `pgvector` | Provisioned automatically in `backend/docker-compose.yml` |
| `REDIS_URL` | Distributed Rate Limiting / Cache | Provisioned in `backend/docker-compose.yml` |
| `GEMINI_API_KEY` / `GEMINI_MODEL` | Google Gemini Cloud AI | Optional — configure any one or more providers |
| `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` | Anthropic Claude Cloud AI | Optional |
| `OPENAI_API_KEY` / `OPENAI_MODEL` | OpenAI Cloud AI | Optional |

When zero external AI keys are set, the backend truthfully returns `provider: "local_grounded_fallback"` and `is_fallback: true` rather than fabricating a cloud LLM response.

## 3. Pending Third-Party Productivity Integrations (OAuth 2.0)

| Service | UI Status | Required External Configuration |
|---|---|---|
| **Gmail** | `notConnected` / `pendingConfiguration` | Create Google Cloud OAuth 2.0 Web/iOS Client (`GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `gmail.send` / `gmail.readonly` scopes) & complete Google verification. Sending email remains strictly HIGH RISK (explicit user approval required). |
| **Google Calendar** | `notConnected` / `pendingConfiguration` | Enable Google Calendar API on the same Google Cloud project and wire OAuth callback token exchange in `/api/v1/integrations/connect`. |
| **External Cloud Storage** | `notConnected` / `pendingConfiguration` | Register Google Drive / Dropbox / OneDrive OAuth apps. Native local file import via iOS Files (`fileImporter`) works offline today. |
| **External Document Services** | `notConnected` / `pendingConfiguration` | Optional external OCR/transcription API. Native local PDFKit, DOCX, TXT, Markdown, and Vision OCR extraction work offline today. |
