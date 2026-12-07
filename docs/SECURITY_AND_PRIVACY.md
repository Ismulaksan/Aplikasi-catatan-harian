# DAYNOTE AI — Security & Privacy Architecture

## 1. Zero Hardcoded Secrets
- **No AI provider API keys** (OpenAI, Anthropic, Gemini) are embedded anywhere in the iOS binary or git repository.
- External LLM calls flow exclusively through the authenticated FastAPI backend, which reads provider credentials from environment variables (`backend/.env`).

## 2. Credential & Data Protection on iOS
- **Keychain Services** (`KeychainService.swift`): JWT access tokens, refresh tokens, and the local AES-256 master key are stored with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
- **Encryption at Rest** (`LocalEncryptionService.swift`): Uses Apple CryptoKit `AES.GCM` (256-bit) for sensitive attachments and encrypted backups, paired with iOS `.completeFileProtection` on queued sync files.
- **Transport Security (TLS)**: `NSAllowsArbitraryLoads = false` in `Info.plist`, plus runtime enforcement in `BackendAPIClient` rejecting non-HTTPS URLs for all non-localhost servers.
- **Transient Voice Processing**: `VoiceAssistantService` streams microphone buffers directly to `SFSpeechAudioBufferRecognitionRequest` in memory and **never writes audio recordings to disk by default**.

## 3. Privacy & Memory Consent Controls
- **No AI Assumptions as Facts**: `MemoryPolicyEngine` forces `.inferred` memories to start as `.pending` and never surfaces unapproved or expired facts during recall or LLM prompt assembly.
- **Automatic Sensitivity Screening**: Patterns matching credentials, passwords, OTPs, NIK/KTP/NPWP/SSN, bank/card numbers, or medical/financial data are classified `.sensitive` or `.highlySensitive`, forced to require explicit user approval, and **excluded from cloud AI transmission** by `ConsentManager`.
- **Local-Only Mode**: Users can lock AI routing to `.localOnly` in Settings, ensuring zero data leaves the device.
- **Full Deletion & Portability**: Settings → Data Management supports one-tap JSON export and irreversible local account/memory/index wipe.

## 4. Non-Bypassable Balanced Autonomy Guardrails
Both `DayNoteCore/Autonomy/AutonomyPolicyEngine.swift` (client) and `backend/app/ai/orchestrator.py` (server) enforce the same safety invariants:
- `delete_data_permanently`, `send_email`, `send_external_message`, `share_document`, `modify_external_calendar_event`, `execute_transaction`, and sensitive memory writes are classified **HIGH RISK**.
- Even if an AI instruction sets `aiRequestedBypass = true` or requests skipping confirmation, both engines force `.requireConfirmation` / `awaitingApproval`.
- Every tool execution (auto-approved, awaiting approval, rejected, succeeded, or failed) writes an immutable `AIActionLog` entry.
- The assistant never reports an action as completed before receiving a verified `.succeeded` result.

## 5. Backend Security Controls
- **HS256 JWT Authentication** with short-lived access tokens (`3600s`), rotating refresh tokens, and explicit revocation on refresh and sign-out.
- **Per-User Rate Limiting** (`SlidingWindowRateLimiter`, default 120 req/min/user; Redis-ready for multi-worker deployments).
- **Row-Level Security (RLS)** enabled across all 20 user-scoped tables in `001_initial_schema.sql`.
