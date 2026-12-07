from __future__ import annotations

import os
import secrets
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    env: str
    jwt_secret: str
    access_ttl_seconds: int
    refresh_ttl_seconds: int
    rate_limit_per_minute: int
    database_url: str
    redis_url: str
    supabase_url: str
    supabase_publishable_key: str
    supabase_secret_key: str
    default_ai_provider: str
    openai_api_key: str
    openai_model: str
    anthropic_api_key: str
    anthropic_model: str
    gemini_api_key: str
    gemini_model: str
    google_client_id: str
    google_client_secret: str

    @classmethod
    def from_env(cls) -> "Settings":
        env = os.getenv("DAYNOTE_ENV", "development")
        jwt_secret = os.getenv("DAYNOTE_JWT_SECRET", "")
        if not jwt_secret:
            if env == "production":
                raise RuntimeError("DAYNOTE_JWT_SECRET must be set in production.")
            # Ephemeral development secret (never hardcoded credential)
            jwt_secret = secrets.token_hex(32)
        return cls(
            env=env,
            jwt_secret=jwt_secret,
            access_ttl_seconds=int(os.getenv("DAYNOTE_ACCESS_TTL_SECONDS", "3600")),
            refresh_ttl_seconds=int(os.getenv("DAYNOTE_REFRESH_TTL_SECONDS", "2592000")),
            rate_limit_per_minute=int(os.getenv("DAYNOTE_RATE_LIMIT_PER_MINUTE", "120")),
            database_url=os.getenv("DATABASE_URL", ""),
            redis_url=os.getenv("REDIS_URL", ""),
            supabase_url=os.getenv("SUPABASE_URL", ""),
            supabase_publishable_key=os.getenv("SUPABASE_PUBLISHABLE_KEY", ""),
            supabase_secret_key=os.getenv("SUPABASE_SECRET_KEY", ""),
            default_ai_provider=os.getenv("DAYNOTE_DEFAULT_AI_PROVIDER", "auto"),
            openai_api_key=os.getenv("OPENAI_API_KEY", ""),
            openai_model=os.getenv("OPENAI_MODEL", "gpt-4o-mini"),
            anthropic_api_key=os.getenv("ANTHROPIC_API_KEY", ""),
            anthropic_model=os.getenv("ANTHROPIC_MODEL", "claude-3-5-sonnet-latest"),
            gemini_api_key=os.getenv("GEMINI_API_KEY", ""),
            gemini_model=os.getenv("GEMINI_MODEL", "gemini-2.5-flash"),
            google_client_id=os.getenv("GOOGLE_CLIENT_ID", ""),
            google_client_secret=os.getenv("GOOGLE_CLIENT_SECRET", ""),
        )
