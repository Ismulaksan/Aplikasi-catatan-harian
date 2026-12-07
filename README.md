# DAYNOTE AI — Your Adaptive Personal AI Assistant

> *"An intelligent companion that understands you, remembers what matters, organizes your life, and helps you get things done."*

DAYNOTE AI is a native iOS Personal AI Assistant combining **Local-First SwiftData storage**, **Hybrid On-Device & Cloud AI Routing**, a **Modular Multi-Agent Architecture (1 Main Orchestrator + 8 Specialized Agents)**, **Persistent 4-Layer Personal Memory**, **RAG Knowledge Center with Source Attribution**, **Automatic Task Extraction**, **Two-Way Voice Assistant**, **Native Siri App Intents**, **Interactive WidgetKit Widgets**, and a **Modular FastAPI + PostgreSQL (`pgvector`) Backend**.

## Four Core Product Pillars

1. **Adaptive Personality** — Dynamically adapts between *Professional*, *Friendly*, *Strategic*, *Academic*, and *Concise* tones based on context (`Adaptive` default, manual override supported).
2. **Adaptive Language** — Native Bahasa Indonesia & English detection, contextual bilingual understanding, and explicit language switching.
3. **Balanced Autonomy** — Low-risk actions execute smoothly, medium-risk actions request confirmation, and high-risk or external actions **always** require explicit user approval (enforced by a non-bypassable policy floor on both iOS and backend).
4. **Hybrid Design** — Apple Premium Minimalism fused with a Futuristic AI Experience (Deep Navy & Electric Violet dark palette, Warm White & Deep Violet light palette, SF Pro Dynamic Type, Interactive 5-state AI Orb, Reduce Motion & VoiceOver support).

## Repository Structure

```text
.
├── ios/
│   ├── DayNoteAI.xcodeproj/        # Ready-to-open Xcode project (App + Widgets + Unit/UI Tests)
│   ├── project.yml                 # XcodeGen manifest kept in sync with project.pbxproj
│   ├── Packages/DayNoteCore/       # Pure Swift 6 domain, NLP, RAG, Planning, Multi-Agent & Policy core
│   ├── DayNoteAI/                  # Native SwiftUI iOS App (5 tabs, 21 SwiftData models, Voice, Siri, EventKit)
│   ├── DayNoteWidgets/             # 5 WidgetKit widgets (incl. Interactive Today's Tasks widget)
│   ├── DayNoteAITests/             # SwiftData + AI Tool Execution + Autonomy Integration Tests
│   └── DayNoteAIUITests/           # XCUITest Navigation, Quick Capture, Voice & Accessibility Tests
├── backend/
│   ├── migrations/001_initial_schema.sql  # All 21 entities in PostgreSQL 16 + pgvector + RLS policies
│   ├── app/                        # FastAPI API (/api/v1/*), JWT Auth, Rate Limiting, Multi-Provider AI Gateway
│   ├── tests/test_backend.py       # Automated Backend Security, Isolation, Autonomy & RAG Tests
│   ├── Dockerfile & docker-compose.yml
│   └── .env.example
├── docs/
│   ├── ARCHITECTURE.md
│   ├── DATABASE_SCHEMA.md
│   ├── SECURITY_AND_PRIVACY.md
│   ├── INTEGRATIONS_AND_CONFIG.md
│   └── DEPLOYMENT_AND_APPSTORE.md
└── scripts/
    ├── generate_xcodeproj.py
    └── verify_all.sh
```

## Quick Start

### 1. Run Automated Verification Locally
```bash
bash scripts/verify_all.sh
```
This runs:
- `DayNoteCore` Swift Testing suite (18 tests across 7 suites)
- `DayNoteAI` full iOS SwiftUI/SwiftData/AppIntents/FoundationModels typecheck
- `DayNoteWidgets` WidgetKit extension typecheck
- Property list, entitlements, Privacy Manifest & `project.pbxproj` lint checks
- Backend Python security, user-isolation, autonomy, RAG & report tests + bytecode compilation

### 2. Run on iPhone / iOS Simulator (Xcode 16+)
1. Open `ios/DayNoteAI.xcodeproj` in Xcode on macOS.
2. Select your Apple Developer Team in **Signing & Capabilities** for `DayNoteAI` and `DayNoteWidgets`.
3. Choose an iOS 18+ Simulator or physical iPhone and press **Run (⌘R)**.
4. Press **Test (⌘U)** to execute `DayNoteCoreTests`, `DayNoteAITests`, and `DayNoteAIUITests`.

### 3. Run the Cloud AI Backend (Optional — App Works Fully Offline)
```bash
cd backend
cp .env.example .env
# Edit .env to set DAYNOTE_JWT_SECRET and at least one AI provider key (OPENAI/ANTHROPIC/GEMINI)
docker compose up --build
```
Then enter your backend HTTPS URL in **DAYNOTE AI → Settings → Account & Cloud Backend**.

## Transparent Environment & External Dependency Notes

- **Authoring machine verification**: This codebase was authored on macOS with Apple Command Line Tools (`Swift 6.4.2`, `MacOSX26.5.sdk` / `MacOSX27.sdk`) without full Xcode/iOS Simulator installed. Accordingly:
  - `DayNoteCore` is compiled and executed end-to-end via `swift test`.
  - All 34 iOS app Swift files and 11 WidgetKit Swift files are strictly typechecked via `swiftc -typecheck` against real Apple framework interfaces (`SwiftUI`, `SwiftData`, `FoundationModels`, `AppIntents`, `WidgetKit`, `EventKit`, `UserNotifications`, `Speech`, `AVFoundation`, `Charts`, `PDFKit`, `Vision`, `CryptoKit`).
  - Final simulator/device UI test execution (`xcodebuild test`) and App Store archive require full Xcode with an Apple Developer signing identity (documented in [`docs/DEPLOYMENT_AND_APPSTORE.md`](docs/DEPLOYMENT_AND_APPSTORE.md)).
- **No fabricated external integrations**: Gmail, Google Calendar, external Cloud Storage, and third-party Document Services honestly report `notConnected` / `pendingConfiguration` until OAuth 2.0 credentials are configured (see [`docs/INTEGRATIONS_AND_CONFIG.md`](docs/INTEGRATIONS_AND_CONFIG.md)).
