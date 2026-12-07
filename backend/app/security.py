from __future__ import annotations

import base64
import hashlib
import hmac
import json
import time
import uuid
from collections import defaultdict, deque
from typing import Any, Deque, Dict, Optional, Set, Tuple


class AuthError(Exception):
    def __init__(self, message: str, status_code: int = 401):
        super().__init__(message)
        self.message = message
        self.status_code = status_code


class RateLimitError(Exception):
    def __init__(self, message: str = "Rate limit exceeded. Please retry shortly."):
        super().__init__(message)
        self.message = message
        self.status_code = 429


def _b64url_encode(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def _b64url_decode(data: str) -> bytes:
    padding = "=" * (-len(data) % 4)
    return base64.urlsafe_b64decode(data + padding)


class JWTManager:
    """RFC 7519 HS256 JWT issuer & verifier with refresh token revocation support."""

    def __init__(self, secret: str, access_ttl: int = 3600, refresh_ttl: int = 2592000):
        self._secret = secret.encode("utf-8")
        self.access_ttl = access_ttl
        self.refresh_ttl = refresh_ttl
        self._revoked_jti: Set[str] = set()

    def issue_token_pair(self, user_id: str, email: str = "") -> Dict[str, Any]:
        now = int(time.time())
        access_jti = str(uuid.uuid4())
        refresh_jti = str(uuid.uuid4())
        access = self._encode({
            "sub": user_id,
            "email": email,
            "typ": "access",
            "jti": access_jti,
            "iat": now,
            "exp": now + self.access_ttl,
        })
        refresh = self._encode({
            "sub": user_id,
            "email": email,
            "typ": "refresh",
            "jti": refresh_jti,
            "iat": now,
            "exp": now + self.refresh_ttl,
        })
        return {
            "access_token": access,
            "refresh_token": refresh,
            "token_type": "bearer",
            "expires_in": self.access_ttl,
            "user_id": user_id,
        }

    def verify(self, token: str, expected_type: str = "access") -> Dict[str, Any]:
        parts = token.split(".")
        if len(parts) != 3:
            raise AuthError("Malformed JWT token.")
        header_b64, payload_b64, sig_b64 = parts
        signing_input = f"{header_b64}.{payload_b64}".encode("ascii")
        expected_sig = hmac.new(self._secret, signing_input, hashlib.sha256).digest()
        try:
            actual_sig = _b64url_decode(sig_b64)
        except Exception as exc:
            raise AuthError("Invalid JWT signature encoding.") from exc
        if not hmac.compare_digest(expected_sig, actual_sig):
            raise AuthError("Invalid JWT signature.")
        try:
            payload = json.loads(_b64url_decode(payload_b64).decode("utf-8"))
        except Exception as exc:
            raise AuthError("Corrupt JWT payload.") from exc
        if payload.get("typ") != expected_type:
            raise AuthError(f"Expected {expected_type} token.")
        if int(payload.get("exp", 0)) < int(time.time()):
            raise AuthError("Authentication token has expired.")
        if payload.get("jti") in self._revoked_jti:
            raise AuthError("Token has been revoked.")
        return payload

    def revoke(self, token: str) -> None:
        try:
            payload = self.verify(token, expected_type="access")
            self._revoked_jti.add(payload["jti"])
        except AuthError:
            try:
                payload = self.verify(token, expected_type="refresh")
                self._revoked_jti.add(payload["jti"])
            except AuthError:
                pass

    def _encode(self, payload: Dict[str, Any]) -> str:
        header = _b64url_encode(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode("utf-8"))
        body = _b64url_encode(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
        sig = _b64url_encode(hmac.new(self._secret, f"{header}.{body}".encode("ascii"), hashlib.sha256).digest())
        return f"{header}.{body}.{sig}"


class SlidingWindowRateLimiter:
    """In-memory sliding-window rate limiter (swap for Redis Lua script in multi-worker prod)."""

    def __init__(self, max_requests_per_minute: int = 120):
        self.limit = max(1, max_requests_per_minute)
        self._buckets: Dict[str, Deque[float]] = defaultdict(deque)

    def check(self, key: str) -> Tuple[bool, int]:
        now = time.time()
        window_start = now - 60.0
        bucket = self._buckets[key]
        while bucket and bucket[0] < window_start:
            bucket.popleft()
        if len(bucket) >= self.limit:
            return False, 0
        bucket.append(now)
        return True, self.limit - len(bucket)
