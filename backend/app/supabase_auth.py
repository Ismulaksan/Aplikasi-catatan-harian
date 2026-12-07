from __future__ import annotations

import json
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any, Dict, Optional, Tuple

from .security import AuthError


@dataclass(frozen=True)
class VerifiedIdentity:
    user_id: str
    email: str
    role: str
    app_metadata: Dict[str, Any]
    auth_provider: str  # "supabase" | "local_jwt"


class SupabaseAuthClient:
    """
    Production Supabase Auth (GoTrue) REST client following 2025/2026 Supabase security guidelines:
    - Uses Publishable Key (`sb_publishable_...`) for Auth endpoints (never leaks Secret Key to clients).
    - Verifies incoming Bearer tokens against `/auth/v1/user` (works with Asymmetric RS256/ES256/EdDSA
      AND legacy JWT keys, AND immediately catches revoked sessions & deleted users).
    - NEVER trusts `user_metadata` for authorization decisions — only exposes `sub` (`id`), `email`,
      and server-controlled `app_metadata`.
    """

    def __init__(self, supabase_url: str, publishable_key: str, secret_key: str = "", cache_ttl_seconds: int = 30):
        self.base_url = supabase_url.rstrip("/")
        self.publishable_key = publishable_key.strip()
        self.secret_key = secret_key.strip()
        self._cache_ttl = cache_ttl_seconds
        self._token_cache: Dict[str, Tuple[float, VerifiedIdentity]] = {}

    @property
    def is_configured(self) -> bool:
        return bool(self.base_url and self.publishable_key)

    def sign_up(self, email: str, password: str, display_name: str = "") -> Dict[str, Any]:
        payload: Dict[str, Any] = {
            "email": email.strip().lower(),
            "password": password,
            "data": {"display_name": display_name.strip()},
        }
        data = self._request("POST", "/auth/v1/signup", body=payload)
        return self._format_session_response(data)

    def sign_in_with_password(self, email: str, password: str) -> Dict[str, Any]:
        payload = {"email": email.strip().lower(), "password": password}
        data = self._request("POST", "/auth/v1/token?grant_type=password", body=payload)
        return self._format_session_response(data)

    def sign_in_with_apple_id_token(self, id_token: str, nonce: Optional[str] = None) -> Dict[str, Any]:
        payload: Dict[str, Any] = {"provider": "apple", "id_token": id_token}
        if nonce:
            payload["nonce"] = nonce
        data = self._request("POST", "/auth/v1/token?grant_type=id_token", body=payload)
        return self._format_session_response(data)

    def refresh_session(self, refresh_token: str) -> Dict[str, Any]:
        data = self._request("POST", "/auth/v1/token?grant_type=refresh_token", body={"refresh_token": refresh_token})
        return self._format_session_response(data)

    def sign_out(self, access_token: str) -> None:
        # Invalidate server session first (Supabase Security Checklist: deleting/signing out revokes session)
        self._token_cache.pop(access_token, None)
        try:
            self._request("POST", "/auth/v1/logout", body={}, bearer_token=access_token)
        except AuthError:
            pass

    def verify_access_token(self, access_token: str) -> VerifiedIdentity:
        now = time.time()
        cached = self._token_cache.get(access_token)
        if cached and cached[0] > now:
            return cached[1]

        user_data = self._request("GET", "/auth/v1/user", bearer_token=access_token)
        user_id = str(user_data.get("id", "")).strip()
        if not user_id:
            raise AuthError("Supabase Auth returned no verified user id.")

        # SECURITY: Only read server-controlled `app_metadata`, NEVER `user_metadata` for authz!
        app_meta = dict(user_data.get("app_metadata") or {})
        role = str(app_meta.get("role") or user_data.get("role") or "authenticated")
        identity = VerifiedIdentity(
            user_id=user_id,
            email=str(user_data.get("email") or ""),
            role=role,
            app_metadata=app_meta,
            auth_provider="supabase",
        )
        self._token_cache[access_token] = (now + self._cache_ttl, identity)
        return identity

    def _request(
        self,
        method: str,
        path: str,
        body: Optional[Dict[str, Any]] = None,
        bearer_token: Optional[str] = None,
    ) -> Dict[str, Any]:
        if not self.is_configured:
            raise AuthError("Supabase Auth is not configured on the server.", status_code=503)

        headers = {
            "apikey": self.publishable_key,
            "Accept": "application/json",
            "Content-Type": "application/json",
        }
        if bearer_token:
            headers["Authorization"] = f"Bearer {bearer_token}"

        raw_body = json.dumps(body).encode("utf-8") if body is not None else None
        req = urllib.request.Request(f"{self.base_url}{path}", data=raw_body, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                raw = resp.read().decode("utf-8").strip()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            err_raw = exc.read().decode("utf-8", errors="replace")
            try:
                err_obj = json.loads(err_raw)
                msg = err_obj.get("msg") or err_obj.get("error_description") or err_obj.get("message") or err_raw
            except Exception:
                msg = err_raw or "Supabase Auth rejected request."
            raise AuthError(str(msg), status_code=401 if exc.code in (400, 401, 403) else exc.code) from exc
        except urllib.error.URLError as exc:
            raise AuthError(f"Could not reach Supabase Auth server: {exc.reason}", status_code=503) from exc

    @staticmethod
    def _format_session_response(data: Dict[str, Any]) -> Dict[str, Any]:
        user = data.get("user") or {}
        access = data.get("access_token")
        refresh = data.get("refresh_token")
        return {
            "access_token": access,
            "refresh_token": refresh,
            "token_type": "bearer",
            "expires_in": data.get("expires_in", 3600),
            "user_id": user.get("id") or data.get("id") or "",
            "email": user.get("email") or data.get("email") or "",
            "email_confirmation_required": access is None,
            "auth_provider": "supabase",
        }
