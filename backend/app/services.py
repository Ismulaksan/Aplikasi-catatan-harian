from __future__ import annotations

import hashlib
import hmac
import secrets
from typing import Any, Dict, List, Optional

from .ai.orchestrator import BackendOrchestrator
from .ai.providers import ModelGateway
from .config import Settings
from .database import DayNoteRepository
from .security import AuthError, JWTManager, RateLimitError, SlidingWindowRateLimiter
from .supabase_auth import SupabaseAuthClient, VerifiedIdentity


def _hash_password(password: str, salt: Optional[str] = None) -> str:
    salt_hex = salt or secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt_hex), 120_000).hex()
    return f"{salt_hex}${digest}"


def _verify_password(password: str, stored_hash: str) -> bool:
    if "$" not in stored_hash:
        return False
    salt_hex, expected = stored_hash.split("$", 1)
    candidate = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt_hex), 120_000).hex()
    return hmac.compare_digest(candidate, expected)


class DayNoteBackendService:
    """
    Framework-agnostic backend application service backing every /api/v1 endpoint (spec §25).
    Supports Supabase Auth (2025/2026 Publishable/Secret keys + active session verification)
    with seamless fallback to local PBKDF2 + HS256 JWT auth for offline development/testing.
    """

    def __init__(self, settings: Optional[Settings] = None, supabase_auth: Optional[SupabaseAuthClient] = None):
        self.settings = settings or Settings.from_env()
        self.repo = DayNoteRepository()
        self.jwt = JWTManager(self.settings.jwt_secret, self.settings.access_ttl_seconds, self.settings.refresh_ttl_seconds)
        self.supabase_auth = supabase_auth or SupabaseAuthClient(
            supabase_url=self.settings.supabase_url,
            publishable_key=self.settings.supabase_publishable_key,
            secret_key=self.settings.supabase_secret_key,
        )
        self._local_passwords: Dict[str, str] = {}
        self.rate_limiter = SlidingWindowRateLimiter(self.settings.rate_limit_per_minute)
        self.gateway = ModelGateway(self.settings)
        self.orchestrator = BackendOrchestrator(self.repo, self.gateway)

    @property
    def auth_provider_name(self) -> str:
        return "supabase" if self.supabase_auth.is_configured else "local_jwt"

    def authenticate_identity(self, authorization_header: Optional[str]) -> VerifiedIdentity:
        if not authorization_header or not authorization_header.lower().startswith("bearer "):
            raise AuthError("Missing Bearer token. Authentication is required for this protected route.")
        token = authorization_header.split(" ", 1)[1].strip()
        if not token:
            raise AuthError("Empty Bearer token.")

        if self.supabase_auth.is_configured:
            identity = self.supabase_auth.verify_access_token(token)
        else:
            payload = self.jwt.verify(token, expected_type="access")
            identity = VerifiedIdentity(
                user_id=str(payload["sub"]),
                email=str(payload.get("email", "")),
                role="authenticated",
                app_metadata={"provider": "local_jwt"},
                auth_provider="local_jwt",
            )

        allowed, _ = self.rate_limiter.check(identity.user_id)
        if not allowed:
            raise RateLimitError()
        return identity

    def authenticate(self, authorization_header: Optional[str]) -> str:
        return self.authenticate_identity(authorization_header).user_id

    # MARK: AUTH (Public auth routes + protected /me)

    def sign_up(self, email: str, password: str, display_name: str = "") -> Dict[str, Any]:
        clean_email = email.strip().lower()
        if not clean_email or "@" not in clean_email:
            raise ValueError("A valid email address is required.")
        if len(password or "") < 8:
            raise ValueError("Password must be at least 8 characters long.")

        if self.supabase_auth.is_configured:
            return self.supabase_auth.sign_up(email=clean_email, password=password, display_name=display_name)

        if clean_email in self._local_passwords:
            raise ValueError("An account with this email already exists. Please sign in.")
        user = self.repo.upsert_user(email=clean_email, display_name=display_name)
        self._local_passwords[clean_email] = _hash_password(password)
        tokens = self.jwt.issue_token_pair(user_id=user["id"], email=user["email"])
        tokens["email"] = user["email"]
        tokens["auth_provider"] = "local_jwt"
        tokens["email_confirmation_required"] = False
        return tokens

    def sign_in(
        self,
        email: str,
        display_name: str = "",
        password: Optional[str] = None,
        apple_identity_token: Optional[str] = None,
    ) -> Dict[str, Any]:
        if self.supabase_auth.is_configured:
            if apple_identity_token:
                return self.supabase_auth.sign_in_with_apple_id_token(id_token=apple_identity_token)
            if not password:
                raise ValueError("Password is required to sign in with Supabase Auth.")
            return self.supabase_auth.sign_in_with_password(email=email, password=password)

        clean_email = email.strip().lower()
        if not clean_email or "@" not in clean_email:
            raise ValueError("A valid email address is required.")

        stored_hash = self._local_passwords.get(clean_email)
        if stored_hash is not None:
            if not password or not _verify_password(password, stored_hash):
                raise AuthError("Invalid email or password.")
        elif password:
            if len(password) < 8:
                raise ValueError("Password must be at least 8 characters long.")
            self._local_passwords[clean_email] = _hash_password(password)

        user = self.repo.upsert_user(email=clean_email, display_name=display_name)
        tokens = self.jwt.issue_token_pair(user_id=user["id"], email=user["email"])
        tokens["email"] = user["email"]
        tokens["auth_provider"] = "local_jwt"
        return tokens

    def refresh(self, refresh_token: str) -> Dict[str, Any]:
        if self.supabase_auth.is_configured:
            return self.supabase_auth.refresh_session(refresh_token)
        payload = self.jwt.verify(refresh_token, expected_type="refresh")
        self.jwt.revoke(refresh_token)
        tokens = self.jwt.issue_token_pair(user_id=str(payload["sub"]), email=str(payload.get("email", "")))
        tokens["auth_provider"] = "local_jwt"
        return tokens

    def sign_out(self, authorization_header: Optional[str]) -> Dict[str, str]:
        if authorization_header and authorization_header.lower().startswith("bearer "):
            token = authorization_header.split(" ", 1)[1].strip()
            if self.supabase_auth.is_configured:
                self.supabase_auth.sign_out(token)
            else:
                self.jwt.revoke(token)
        return {"status": "signed_out"}

    def get_current_user_profile(self, authorization_header: Optional[str]) -> Dict[str, Any]:
        identity = self.authenticate_identity(authorization_header)
        return {
            "user_id": identity.user_id,
            "email": identity.email,
            "role": identity.role,
            "auth_provider": identity.auth_provider,
            "app_metadata": identity.app_metadata,
        }

    # MARK: AI

    def ai_chat(self, user_id: str, payload: Dict[str, Any]) -> Dict[str, Any]:
        message = str(payload.get("message", "")).strip()
        if not message:
            raise ValueError("message is required.")
        return self.orchestrator.chat(
            user_id=user_id,
            message=message,
            language=str(payload.get("language", "id")),
            personality=str(payload.get("personality", "adaptive")),
            system_prompt=payload.get("system_prompt"),
            allowed_memory_summaries=payload.get("allowed_memory_summaries"),
        )

    def ai_execute(self, user_id: str, payload: Dict[str, Any]) -> Dict[str, Any]:
        return self.orchestrator.execute_tool(
            user_id=user_id,
            tool_name=str(payload.get("tool_name", "")),
            parameters=dict(payload.get("parameters") or {}),
            user_approved=bool(payload.get("user_approved", False)),
            touches_external=bool(payload.get("touches_external", False)),
        )

    def ai_summarize(self, user_id: str, text: str, language: str = "id") -> Dict[str, Any]:
        clean = text.strip()
        if not clean:
            raise ValueError("text is required to summarize.")
        sentences = [s.strip() for s in clean.replace("\n", ".").split(".") if s.strip()]
        extractive = ". ".join(sentences[:3]) + ("." if sentences else "")
        res = self.gateway.complete(
            system_prompt=f"Summarize accurately in {language}. Do not invent facts outside the input text.",
            user_message=clean,
            grounded_fallback=extractive,
        )
        return {"summary": res.reply, "provider": res.provider, "is_fallback": res.is_fallback}

    def ai_plan(self, user_id: str, horizon: str = "daily") -> Dict[str, Any]:
        open_tasks = [t for t in self.repo.list_tasks(user_id) if t["status"] in ("notStarted", "inProgress", "overdue")]
        rank = {"urgent": 4, "high": 3, "medium": 2, "low": 1}
        ordered = sorted(open_tasks, key=lambda t: (-rank.get(t["priority"], 2), t.get("due_date") or "9999"))
        return {
            "horizon": horizon,
            "prioritized_tasks": ordered[:10],
            "scheduled_events": self.repo.list_events(user_id),
        }

    def ai_search(self, user_id: str, query: str, limit: int = 5) -> Dict[str, Any]:
        return {"query": query, "results": self.repo.search_knowledge(user_id, query, limit=limit)}

    # MARK: REPORTS (Honest when data is empty — spec §18)

    def report(self, user_id: str, period: str) -> Dict[str, Any]:
        tasks = self.repo.list_tasks(user_id)
        events = self.repo.list_events(user_id)
        projects = self.repo.list_projects(user_id)
        completed = [t for t in tasks if t["status"] == "completed"]
        overdue = [t for t in tasks if t["status"] == "overdue"]
        total = len(tasks)
        has_data = (total + len(events) + len(projects)) > 0
        rate: Optional[float] = None if total == 0 else round(len(completed) / float(total), 4)
        return {
            "period": period,
            "has_sufficient_data": has_data,
            "tasks_created": total,
            "tasks_completed": len(completed),
            "overdue_tasks": len(overdue),
            "events_count": len(events),
            "completion_rate": rate,
            "projects_count": len(projects),
        }

    # MARK: INTEGRATIONS (Honest status — spec §20)

    def connect_integration(self, user_id: str, provider: str) -> Dict[str, Any]:
        if provider in ("gmail", "google_calendar"):
            if not self.settings.google_client_id or not self.settings.google_client_secret:
                return self.repo.upsert_integration(
                    user_id,
                    provider,
                    status="pendingConfiguration",
                    note="GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET must be configured on the server before OAuth sign-in.",
                )
        return self.repo.upsert_integration(user_id, provider, status="notConnected", note="OAuth handshake required.")
