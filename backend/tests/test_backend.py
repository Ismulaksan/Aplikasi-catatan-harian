"""
Automated Backend Test Suite (Auth, User Isolation, Rate Limiting, Balanced Autonomy,
RAG Search & Memory Deletion Cascade, Honest Reports, and Integration Status).
Runs with zero third-party dependencies via Python unittest AND pytest.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from app.config import Settings
from app.security import AuthError, RateLimitError
from app.services import DayNoteBackendService
from app.supabase_auth import SupabaseAuthClient, VerifiedIdentity


def make_service(rate_limit: int = 120, supabase_auth=None) -> DayNoteBackendService:
    settings = Settings(
        env="test",
        jwt_secret="unit-test-secret-key-at-least-32-bytes-long",
        access_ttl_seconds=3600,
        refresh_ttl_seconds=86400,
        rate_limit_per_minute=rate_limit,
        database_url="",
        redis_url="",
        supabase_url="",
        supabase_publishable_key="",
        supabase_secret_key="",
        default_ai_provider="auto",
        openai_api_key="",
        openai_model="gpt-4o-mini",
        anthropic_api_key="",
        anthropic_model="claude-3-5-sonnet-latest",
        gemini_api_key="",
        gemini_model="gemini-2.5-flash",
        google_client_id="",
        google_client_secret="",
    )
    return DayNoteBackendService(settings=settings, supabase_auth=supabase_auth)


class BackendSecurityAndFunctionalTests(unittest.TestCase):
    def test_auth_lifecycle_refresh_and_revocation(self):
        svc = make_service()
        tokens = svc.sign_in("alice@daynote.ai", "Alice")
        uid = svc.authenticate(f"Bearer {tokens['access_token']}")
        self.assertEqual(uid, tokens["user_id"])

        # Refresh rotates token and revokes old refresh token
        rotated = svc.refresh(tokens["refresh_token"])
        self.assertNotEqual(rotated["refresh_token"], tokens["refresh_token"])
        with self.assertRaises(AuthError):
            svc.refresh(tokens["refresh_token"])

        # Sign-out revokes active access token
        svc.sign_out(f"Bearer {rotated['access_token']}")
        with self.assertRaises(AuthError):
            svc.authenticate(f"Bearer {rotated['access_token']}")

    def test_strict_user_data_isolation(self):
        svc = make_service()
        alice = svc.sign_in("alice@daynote.ai", "Alice")["user_id"]
        bob = svc.sign_in("bob@daynote.ai", "Bob")["user_id"]

        note = svc.repo.create_note(alice, "Confidential SPI Draft", "Internal audit findings Q4")
        self.assertEqual(len(svc.repo.list_notes(bob)), 0)
        self.assertIsNone(svc.repo.update_note(bob, note["id"], {"title": "Hijacked"}))
        self.assertFalse(svc.repo.delete_note(bob, note["id"]))

        # RAG search for Bob must never leak Alice's indexed chunks
        bob_hits = svc.ai_search(bob, "audit SPI Q4")["results"]
        self.assertEqual(len(bob_hits), 0)

    def test_rate_limiting_enforced(self):
        svc = make_service(rate_limit=3)
        token = svc.sign_in("ratelimit@daynote.ai")["access_token"]
        header = f"Bearer {token}"
        for _ in range(3):
            svc.authenticate(header)
        with self.assertRaises(RateLimitError):
            svc.authenticate(header)

    def test_balanced_autonomy_blocks_unapproved_high_risk_actions(self):
        svc = make_service()
        uid = svc.sign_in("user@daynote.ai")["user_id"]
        mem = svc.repo.create_memory(uid, "Jam fokus 09:00-12:00", category="routine", approval_status="approved")

        # High-risk deletion without approval MUST NOT execute
        gated = svc.ai_execute(uid, {
            "tool_name": "delete_data_permanently",
            "parameters": {"target_type": "memory", "target_id": mem["id"]},
            "user_approved": False,
        })
        self.assertEqual(gated["status"], "awaitingApproval")
        self.assertEqual(gated["risk_level"], "high")
        self.assertEqual(len(svc.repo.list_memories(uid)), 1)

        # With explicit approval it succeeds AND purges RAG chunks
        approved = svc.ai_execute(uid, {
            "tool_name": "delete_data_permanently",
            "parameters": {"target_type": "memory", "target_id": mem["id"]},
            "user_approved": True,
        })
        self.assertEqual(approved["status"], "succeeded")
        self.assertEqual(len(svc.repo.list_memories(uid)), 0)
        self.assertEqual(len(svc.ai_search(uid, "jam fokus")["results"]), 0)
        self.assertGreaterEqual(len(svc.repo.list_action_logs(uid)), 2)

    def test_sensitive_and_inferred_memories_always_start_pending(self):
        svc = make_service()
        uid = svc.sign_in("privacy@daynote.ai")["user_id"]
        sens = svc.repo.create_memory(uid, "NIK 3201000000000001", sensitivity="highlySensitive", approval_status="approved")
        inferred = svc.repo.create_memory(uid, "Likes coffee", source_kind="inferred", approval_status="approved")
        self.assertEqual(sens["approval_status"], "pending")
        self.assertEqual(inferred["approval_status"], "pending")
        self.assertEqual(len(svc.repo.list_memories(uid, approved_only=True)), 0)

    def test_honest_reports_and_honest_unconfigured_integrations(self):
        svc = make_service()
        uid = svc.sign_in("honest@daynote.ai")["user_id"]

        empty_report = svc.report(uid, "weekly")
        self.assertFalse(empty_report["has_sufficient_data"])
        self.assertIsNone(empty_report["completion_rate"])

        gmail = svc.connect_integration(uid, "gmail")
        self.assertEqual(gmail["status"], "pendingConfiguration")

        # Fallback chat is transparent when no external API keys exist
        chat = svc.ai_chat(uid, {"message": "Ringkas tugas saya", "language": "id"})
        self.assertTrue(chat["is_fallback"])
        self.assertEqual(chat["provider"], "local_grounded_fallback")

    def test_protected_routes_reject_unauthenticated_and_wrong_password(self):
        svc = make_service()
        # Protected auth check rejects missing, empty, or malformed bearer tokens
        for bad in (None, "", "Basic abc", "Bearer ", "Bearer invalid.jwt.token"):
            with self.assertRaises(AuthError):
                svc.authenticate(bad)
            with self.assertRaises(AuthError):
                svc.get_current_user_profile(bad)

        # Sign-up enforces password length and verifies password on subsequent sign-in
        with self.assertRaises(ValueError):
            svc.sign_up("short@daynote.ai", "1234", "Short")

        created = svc.sign_up("secure@daynote.ai", "StrongPass123!", "Secure User")
        with self.assertRaises(AuthError):
            svc.sign_in("secure@daynote.ai", password="WrongPassword!")

        ok = svc.sign_in("secure@daynote.ai", password="StrongPass123!")
        me = svc.get_current_user_profile(f"Bearer {ok['access_token']}")
        self.assertEqual(me["user_id"], created["user_id"])
        self.assertEqual(me["email"], "secure@daynote.ai")

    def test_supabase_auth_delegation_ignores_user_metadata_for_authz(self):
        class StubSupabaseAuth(SupabaseAuthClient):
            def __init__(self):
                super().__init__("https://example.supabase.co", "sb_publishable_test")
                self.revoked = set()

            def _request(self, method, path, body=None, bearer_token=None):
                if path == "/auth/v1/user":
                    if bearer_token in self.revoked or bearer_token != "valid-sb-jwt":
                        raise AuthError("Invalid or revoked Supabase session")
                    # Simulate attacker placing role="admin" inside editable user_metadata
                    return {
                        "id": "11111111-1111-4111-8111-111111111111",
                        "email": "sb@daynote.ai",
                        "role": "authenticated",
                        "user_metadata": {"role": "admin"},
                        "app_metadata": {"provider": "email"},
                    }
                if path == "/auth/v1/logout":
                    self.revoked.add(bearer_token)
                    return {}
                return {}

        stub = StubSupabaseAuth()
        svc = make_service(supabase_auth=stub)
        self.assertEqual(svc.auth_provider_name, "supabase")

        identity = svc.authenticate_identity("Bearer valid-sb-jwt")
        self.assertEqual(identity.user_id, "11111111-1111-4111-8111-111111111111")
        # Must NEVER elevate role from editable user_metadata!
        self.assertEqual(identity.role, "authenticated")
        self.assertNotEqual(identity.role, "admin")

        # Sign-out revokes session and immediately blocks protected routes
        svc.sign_out("Bearer valid-sb-jwt")
        with self.assertRaises(AuthError):
            svc.authenticate("Bearer valid-sb-jwt")

    def test_supabase_rls_migration_security_audit(self):
        migration = os.path.abspath(
            os.path.join(os.path.dirname(__file__), "..", "..", "supabase", "migrations", "20261207000000_daynote_supabase_auth_rls.sql")
        )
        with open(migration, "r", encoding="utf-8") as fh:
            sql = fh.read()
        self.assertEqual(sql.count("CREATE TABLE IF NOT EXISTS public."), 21)
        self.assertIn("ENABLE ROW LEVEL SECURITY", sql)
        self.assertIn("FORCE ROW LEVEL SECURITY", sql)
        self.assertIn("(select auth.uid())", sql)
        self.assertIn("TO authenticated", sql)
        self.assertIn("WITH CHECK", sql)
        self.assertIn("CREATE OR REPLACE FUNCTION private.handle_new_auth_user()", sql)
        self.assertIn("SET search_path = ''", sql)
        self.assertIn("REVOKE EXECUTE ON FUNCTION private.handle_new_auth_user() FROM PUBLIC, anon, authenticated", sql)
        # Never use deprecated auth.role() inside policies
        self.assertNotIn("auth.role() =", sql)
        # Audit log is append-only (no UPDATE/DELETE grant for authenticated users)
        self.assertIn("GRANT SELECT, INSERT ON TABLE public.ai_action_logs TO authenticated", sql)


if __name__ == "__main__":
    unittest.main()
