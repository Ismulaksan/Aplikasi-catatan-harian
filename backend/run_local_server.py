#!/usr/bin/env python3
"""
DAYNOTE AI Local Live Server (Zero third-party dependencies required).
- Serves ALL /api/v1/* Backend API endpoints backed by DayNoteBackendService.
- Bridges AI Orchestration, Natural Date Parsing, Automatic Task Extraction,
  Daily/Weekly Planning, Conflict Detection, and Balanced Autonomy Policy directly
  to the compiled Swift 6 `DayNoteBridge` executable (DayNoteCore).
- Serves the interactive Hybrid-Design DAYNOTE AI Live Preview at http://127.0.0.1:8000.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Dict, List, Optional
from urllib.parse import parse_qs, urlparse

BACKEND_DIR = Path(__file__).resolve().parent
ROOT_DIR = BACKEND_DIR.parent
STATIC_HTML = BACKEND_DIR / "static" / "index.html"

sys.path.insert(0, str(BACKEND_DIR))

from app.security import AuthError, RateLimitError
from app.services import DayNoteBackendService

service = DayNoteBackendService()

# Persist user-level preferences & journals for the live local session
SESSION_PREFS: Dict[str, Dict[str, Any]] = {}
SESSION_JOURNALS: Dict[str, List[Dict[str, Any]]] = {}
PENDING_PROPOSALS: Dict[str, Dict[str, Dict[str, Any]]] = {}


def find_swift_bridge() -> Optional[Path]:
    build_dir = ROOT_DIR / "ios" / "Packages" / "DayNoteCore" / ".build"
    if not build_dir.exists():
        return None
    for p in build_dir.rglob("DayNoteBridge"):
        if p.is_file() and os.access(p, os.X_OK):
            return p
    return None


SWIFT_BRIDGE_BIN = find_swift_bridge()


def call_swift_core(payload: Dict[str, Any]) -> Dict[str, Any]:
    if not SWIFT_BRIDGE_BIN:
        return {"error": "DayNoteBridge Swift binary not found."}
    proc = subprocess.run(
        [str(SWIFT_BRIDGE_BIN)],
        input=json.dumps(payload).encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=15,
    )
    if proc.returncode != 0:
        return {"error": proc.stderr.decode("utf-8", errors="replace").strip() or "Swift bridge error"}
    return json.loads(proc.stdout.decode("utf-8"))


def build_swift_context(user_id: str, extra: Dict[str, Any]) -> Dict[str, Any]:
    prefs = SESSION_PREFS.setdefault(
        user_id,
        {
            "display_name": "Pengguna DayNote",
            "language": "id",
            "personality": "adaptive",
            "routing_mode": "hybridAuto",
            "auto_execute_low_risk": True,
            "confirm_medium_risk": True,
            "auto_memory_writes": False,
        },
    )
    tasks = service.repo.list_tasks(user_id)
    events = service.repo.list_events(user_id)
    projects = service.repo.list_projects(user_id)
    memories = service.repo.list_memories(user_id)
    chunks = [c for c in service.repo.knowledge_chunks.values() if c["user_id"] == user_id]

    payload: Dict[str, Any] = {
        "userID": user_id,
        "displayName": prefs["display_name"],
        "language": extra.get("language") or prefs["language"],
        "personality": extra.get("personality") or prefs["personality"],
        "routingMode": prefs["routing_mode"],
        "autoExecuteLowRisk": prefs["auto_execute_low_risk"],
        "confirmMediumRisk": prefs["confirm_medium_risk"],
        "autoMemoryWrites": prefs["auto_memory_writes"],
        "tasks": [
            {
                "id": t["id"],
                "title": t["title"],
                "priority": t["priority"],
                "status": t["status"],
                "dueDate": t.get("due_date"),
                "createdAt": t.get("created_at"),
                "completedAt": t.get("completed_at"),
                "estimatedMinutes": 45,
            }
            for t in tasks
        ],
        "events": [
            {
                "id": e["id"],
                "title": e["title"],
                "startDate": e["start_date"],
                "endDate": e["end_date"],
                "isMeeting": bool(e.get("is_meeting")),
                "location": e.get("location"),
            }
            for e in events
        ],
        "projects": [
            {
                "id": p["id"],
                "name": p["name"],
                "deadline": p.get("deadline"),
                "totalTasks": len([t for t in tasks if t.get("project_id") == p["id"]]),
                "completedTasks": len([t for t in tasks if t.get("project_id") == p["id"] and t["status"] == "completed"]),
            }
            for p in projects
        ],
        "memories": [
            {
                "id": m["id"],
                "content": m["content"],
                "category": m["category"],
                "sourceKind": m.get("source_kind", "userStatement"),
                "approvalStatus": m["approval_status"],
                "sensitivity": m.get("sensitivity", "normal"),
            }
            for m in memories
        ],
        "chunks": [
            {
                "id": c["id"],
                "sourceID": c["source_id"],
                "sourceType": c["source_type"],
                "sourceTitle": c["source_title"],
                "sourceDate": c["source_date"],
                "text": c["content_text"],
            }
            for c in chunks
        ],
    }
    payload.update(extra)
    return payload


def execute_swift_proposed_action(user_id: str, action: Dict[str, Any], approved: bool) -> Dict[str, Any]:
    tool = action["tool"]
    params = action.get("parameters") or {}
    if tool == "save_memory_fact":
        if not approved and action.get("verdict") == "requireConfirmation":
            return {"status": "awaitingApproval", "summary": action.get("reason", "Approval required")}
        mem = service.repo.create_memory(
            user_id,
            content=params.get("content", ""),
            category=params.get("category", "other"),
            source_kind="userStatement",
            sensitivity=params.get("sensitivity", "normal"),
            approval_status="approved",
        )
        # Explicitly approved by user overrides sensitive pending initial state
        if approved and mem["approval_status"] != "approved":
            service.repo.update_memory(user_id, mem["id"], {"approval_status": "approved"})
        service.orchestrator._audit(action["action_id"], user_id, tool, action.get("risk", "medium"), "succeeded", params, f"Saved memory: {mem['content']}")
        return {"status": "succeeded", "summary": f"Tersimpan ke memori pribadi: \"{mem['content']}\"", "resource": mem}

    if tool == "create_calendar_event":
        if not approved and action.get("verdict") == "requireConfirmation":
            return {"status": "awaitingApproval", "summary": action.get("reason", "Approval required")}
        ev = service.repo.create_event(
            user_id,
            title=params.get("title", "Agenda"),
            start_date=params.get("start_date", ""),
            end_date=params.get("end_date", ""),
            is_meeting="rapat" in params.get("title", "").lower() or "meeting" in params.get("title", "").lower(),
        )
        service.orchestrator._audit(action["action_id"], user_id, tool, action.get("risk", "medium"), "succeeded", params, f"Created event: {ev['title']}")
        return {"status": "succeeded", "summary": f"Agenda \"{ev['title']}\" ditambahkan ke kalender DayNote.", "resource": ev}

    if tool == "create_project":
        proj = service.repo.create_project(user_id, name=params.get("title", "Project"), deadline=params.get("deadline"))
        service.orchestrator._audit(action["action_id"], user_id, tool, "low", "succeeded", params, f"Created project: {proj['name']}")
        return {"status": "succeeded", "summary": f"Proyek \"{proj['name']}\" berhasil dibuat.", "resource": proj}

    if tool == "create_journal":
        entry = {"date": params.get("date") or "Today", "content": params.get("content", "")}
        SESSION_JOURNALS.setdefault(user_id, []).insert(0, entry)
        service.orchestrator._audit(action["action_id"], user_id, tool, "low", "succeeded", params, "Saved journal entry")
        return {"status": "succeeded", "summary": "Entri jurnal harian berhasil disimpan.", "resource": entry}

    if tool == "create_writing_draft":
        kind = params.get("kind", "general")
        prompt = params.get("prompt", "")
        note = service.repo.create_note(user_id, title=f"Draft ({kind})", body=f"# Draft {kind}\n\nPermintaan: {prompt}\n\n- Poin utama:\n- Tindak lanjut:", category="work", tags=["draft"])
        service.orchestrator._audit(action["action_id"], user_id, tool, "low", "succeeded", params, f"Created draft note {note['id']}")
        return {"status": "succeeded", "summary": f"Draf ({kind}) berhasil disimpan ke Smart Notes.", "resource": note}

    if tool == "create_reminder":
        note = service.repo.create_note(user_id, title=f"Reminder: {params.get('title', '')}", body=f"Scheduled for {params.get('fire_date', '')}", category="personal", tags=["reminder"])
        service.orchestrator._audit(action["action_id"], user_id, tool, "low", "succeeded", params, f"Created reminder {params.get('title', '')}")
        return {"status": "succeeded", "summary": f"Pengingat \"{params.get('title', '')}\" berhasil dijadwalkan.", "resource": note}

    res = service.ai_execute(
        user_id,
        {
            "tool_name": tool,
            "parameters": params,
            "user_approved": approved,
        },
    )
    if res.get("status") == "succeeded":
        return {"status": "succeeded", "summary": f"Berhasil menjalankan {tool}.", "resource": res.get("resource")}
    return {"status": res.get("status", "failed"), "summary": res.get("error") or res.get("result") or "Gagal."}


def seed_labeled_sample_data(user_id: str) -> Dict[str, Any]:
    from datetime import datetime, timedelta, timezone

    now = datetime.now(timezone.utc)
    tomorrow = now + timedelta(days=1)
    p = service.repo.create_project(
        user_id,
        name="[Sample] Audit & Laporan SPI Q4",
        objective="Finalisasi laporan pengendalian internal sebelum akhir minggu",
        deadline=(now + timedelta(days=4)).isoformat(),
    )
    service.repo.create_task(
        user_id,
        title="[Sample] Selesaikan draf laporan SPI",
        description="Review temuan kuartal IV dan lampiran tabel keuangan",
        priority="urgent",
        due_date=tomorrow.replace(hour=10, minute=0, second=0, microsecond=0).isoformat(),
        project_id=p["id"],
    )
    service.repo.create_task(
        user_id,
        title="[Sample] Hubungi bagian keuangan untuk verifikasi",
        description="Konfirmasi realisasi anggaran Q4",
        priority="high",
        due_date=tomorrow.replace(hour=14, minute=0, second=0, microsecond=0).isoformat(),
        project_id=p["id"],
    )
    service.repo.create_note(
        user_id,
        title="[Sample] Catatan Rapat SPI Q4",
        body="Besok saya harus menyelesaikan laporan SPI, menghubungi bagian keuangan, dan mengirim revisi artikel sebelum Jumat. Keputusan utama rapat: verifikasi lampiran audit sebelum diserahkan ke direksi.",
        category="meeting",
        tags=["SPI", "rapat"],
    )
    # Create two intentionally overlapping events so Conflict Detection & Smart Rescheduling can be demonstrated live
    e_start = tomorrow.replace(hour=9, minute=0, second=0, microsecond=0)
    service.repo.create_event(
        user_id,
        title="[Sample] Rapat Sinkronisasi SPI",
        start_date=e_start.isoformat(),
        end_date=(e_start + timedelta(hours=1, minutes=30)).isoformat(),
        location="Ruang Rapat Utama",
        is_meeting=True,
    )
    service.repo.create_event(
        user_id,
        title="[Sample] Review Anggaran Keuangan",
        start_date=(e_start + timedelta(hours=1)).isoformat(),
        end_date=(e_start + timedelta(hours=2)).isoformat(),
        location="Zoom",
        is_meeting=True,
    )
    service.repo.create_memory(
        user_id,
        content="[Sample] Jam fokus utama saya pukul 09.00–12.00 untuk pekerjaan analisis mendalam",
        category="routine",
        source_kind="userManualEntry",
        approval_status="approved",
    )
    service.repo.create_memory(
        user_id,
        content="[Sample] Saya lebih menyukai ringkasan poin terstruktur untuk laporan kerja",
        category="communicationStyle",
        source_kind="inferred",
        approval_status="pending",
    )
    return {"seeded": True}


class DayNoteHTTPHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args: Any) -> None:
        sys.stderr.write(f"[DayNote] {self.address_string()} - {fmt % args}\n")

    def _send_json(self, data: Any, status: int = 200) -> None:
        raw = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def _send_html(self, html_bytes: bytes) -> None:
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(html_bytes)))
        self.end_headers()
        self.wfile.write(html_bytes)

    def _read_json(self) -> Dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0:
            return {}
        raw = self.rfile.read(length)
        return json.loads(raw.decode("utf-8"))

    def _auth(self) -> str:
        return service.authenticate(self.headers.get("Authorization"))

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query)

        try:
            if path in ("/", "/index.html"):
                self._send_html(STATIC_HTML.read_bytes())
                return

            if path == "/health":
                self._send_json({
                    "status": "ok",
                    "version": "1.0.0",
                    "auth_provider": service.auth_provider_name,
                    "swift_core_bridge": bool(SWIFT_BRIDGE_BIN),
                    "configured_ai_providers": service.gateway.available_providers(),
                })
                return

            if path == "/api/v1/auth/me":
                self._send_json(service.get_current_user_profile(self.headers.get("Authorization")))
                return

            user_id = self._auth()

            if path == "/api/v1/bootstrap":
                plan = call_swift_core(build_swift_context(user_id, {"command": "plan"}))
                prefs = SESSION_PREFS.get(user_id, {})
                self._send_json({
                    "user_id": user_id,
                    "preferences": prefs,
                    "tasks": service.repo.list_tasks(user_id),
                    "projects": service.repo.list_projects(user_id),
                    "notes": service.repo.list_notes(user_id),
                    "events": service.repo.list_events(user_id),
                    "memories": service.repo.list_memories(user_id),
                    "journals": SESSION_JOURNALS.get(user_id, []),
                    "action_logs": list(reversed(service.repo.list_action_logs(user_id))),
                    "pending_approvals": list(PENDING_PROPOSALS.get(user_id, {}).values()),
                    "integrations": [
                        {"provider": "apple_calendar", "name": "Apple Calendar (EventKit)", "status": "native_ios_only", "note": "Tersedia langsung di aplikasi native iOS."},
                        {"provider": "siri_shortcuts", "name": "Siri & App Shortcuts", "status": "native_ios_only", "note": "9 App Intents aktif di target iOS."},
                        {"provider": "gmail", "name": "Gmail", "status": "notConnected", "note": "Pending konfigurasi GOOGLE_CLIENT_ID & OAuth 2.0."},
                        {"provider": "google_calendar", "name": "Google Calendar", "status": "notConnected", "note": "Pending konfigurasi GOOGLE_CLIENT_ID & OAuth 2.0."},
                        {"provider": "cloud_storage", "name": "Cloud Storage", "status": "notConnected", "note": "Impor file lokal tersedia; cloud OAuth pending."},
                    ],
                    "plan": plan,
                    "daily_report": service.report(user_id, "daily"),
                    "weekly_report": service.report(user_id, "weekly"),
                })
                return

            if path == "/api/v1/tasks":
                self._send_json({"items": service.repo.list_tasks(user_id)})
            elif path == "/api/v1/notes":
                self._send_json({"items": service.repo.list_notes(user_id)})
            elif path == "/api/v1/projects":
                self._send_json({"items": service.repo.list_projects(user_id)})
            elif path == "/api/v1/calendar":
                self._send_json({"items": service.repo.list_events(user_id)})
            elif path == "/api/v1/memory":
                approved_only = qs.get("approved_only", ["false"])[0].lower() == "true"
                self._send_json({"items": service.repo.list_memories(user_id, approved_only=approved_only)})
            elif path == "/api/v1/reports/daily":
                self._send_json(service.report(user_id, "daily"))
            elif path == "/api/v1/reports/weekly":
                self._send_json(service.report(user_id, "weekly"))
            elif path == "/api/v1/reports/monthly":
                self._send_json(service.report(user_id, "monthly"))
            elif path == "/api/v1/integrations":
                self._send_json({"items": service.repo.list_integrations(user_id)})
            else:
                self._send_json({"error": "Not found"}, status=404)
        except AuthError as exc:
            self._send_json({"error": {"code": "auth_error", "message": exc.message}}, status=exc.status_code)
        except RateLimitError as exc:
            self._send_json({"error": {"code": "rate_limited", "message": exc.message}}, status=exc.status_code)
        except Exception as exc:
            self._send_json({"error": {"code": "internal_error", "message": str(exc)}}, status=500)

    def do_POST(self) -> None:
        path = urlparse(self.path).path
        try:
            body = self._read_json()

            if path == "/api/v1/auth/sign-up":
                res = service.sign_up(
                    email=body.get("email", ""),
                    password=body.get("password", ""),
                    display_name=body.get("display_name", "Pengguna DayNote"),
                )
                if res.get("user_id"):
                    SESSION_PREFS.setdefault(
                        res["user_id"],
                        {
                            "display_name": body.get("display_name", "Pengguna DayNote"),
                            "language": "id",
                            "personality": "adaptive",
                            "routing_mode": "hybridAuto",
                            "auto_execute_low_risk": True,
                            "confirm_medium_risk": True,
                            "auto_memory_writes": False,
                        },
                    )
                self._send_json(res)
                return

            if path == "/api/v1/auth/sign-in":
                res = service.sign_in(
                    email=body.get("email", ""),
                    display_name=body.get("display_name", "Pengguna DayNote"),
                    password=body.get("password"),
                    apple_identity_token=body.get("apple_identity_token"),
                )
                SESSION_PREFS.setdefault(
                    res["user_id"],
                    {
                        "display_name": body.get("display_name", "Pengguna DayNote"),
                        "language": "id",
                        "personality": "adaptive",
                        "routing_mode": "hybridAuto",
                        "auto_execute_low_risk": True,
                        "confirm_medium_risk": True,
                        "auto_memory_writes": False,
                    },
                )
                self._send_json(res)
                return

            if path == "/api/v1/auth/refresh":
                self._send_json(service.refresh(body.get("refresh_token", "")))
                return

            if path == "/api/v1/auth/sign-out":
                self._send_json(service.sign_out(self.headers.get("Authorization")))
                return

            user_id = self._auth()

            if path == "/api/v1/ai/chat":
                # Execute REAL compiled Swift DayNoteCore Multi-Agent Orchestrator!
                swift_res = call_swift_core(build_swift_context(user_id, {
                    "command": "orchestrate",
                    "message": body.get("message", ""),
                }))
                executed_notes: List[str] = []
                pending_for_user = PENDING_PROPOSALS.setdefault(user_id, {})
                new_pending: List[Dict[str, Any]] = []

                for act in swift_res.get("proposed_actions", []):
                    if act["verdict"] == "autoExecute":
                        r = execute_swift_proposed_action(user_id, act, approved=True)
                        executed_notes.append(("✓ " if r["status"] == "succeeded" else "✗ ") + r["summary"])
                    elif act["verdict"] == "requireConfirmation":
                        pending_for_user[act["action_id"]] = act
                        new_pending.append(act)
                        service.orchestrator._audit(act["action_id"], user_id, act["tool"], act["risk"], "awaitingApproval", act.get("parameters", {}), act["reason"])
                    else:
                        executed_notes.append("⊘ " + act["reason"])

                if swift_res.get("intent") == "changeLanguage" and swift_res.get("reply_language"):
                    SESSION_PREFS[user_id]["language"] = swift_res["reply_language"]

                reply = "\n".join(executed_notes) if executed_notes else swift_res.get("reply", "")
                self._send_json({
                    "reply": reply,
                    "agent": swift_res.get("agent", "PersonalAssistantAgent"),
                    "intent": swift_res.get("intent", "generalQuestion"),
                    "reply_language": swift_res.get("reply_language", "id"),
                    "personality": swift_res.get("personality", "adaptive"),
                    "routing_target": swift_res.get("routing_target", "localDeterministic"),
                    "routing_reason": swift_res.get("routing_reason", ""),
                    "citations": swift_res.get("citations", []),
                    "pending_approvals": new_pending,
                    "engine": "Swift 6 DayNoteCore (Compiled Native Bridge)",
                })
                return

            if path == "/api/v1/ai/approve":
                aid = body.get("action_id", "")
                approve = bool(body.get("approve", False))
                pending_map = PENDING_PROPOSALS.setdefault(user_id, {})
                act = pending_map.pop(aid, None)
                if not act:
                    self._send_json({"error": "Pending action not found"}, status=404)
                    return
                if approve:
                    res = execute_swift_proposed_action(user_id, act, approved=True)
                    self._send_json(res)
                else:
                    service.orchestrator._audit(aid, user_id, act["tool"], act["risk"], "rejected", act.get("parameters", {}), "Rejected by user.")
                    self._send_json({"status": "rejected", "summary": f"Tindakan \"{act['human_title']}\" dibatalkan."})
                return

            if path == "/api/v1/ai/extract":
                res = call_swift_core(build_swift_context(user_id, {"command": "extract", "text": body.get("text", "")}))
                self._send_json(res)
                return

            if path == "/api/v1/ai/search":
                self._send_json(service.ai_search(user_id, body.get("query", ""), int(body.get("limit", 5))))
                return

            if path == "/api/v1/ai/plan":
                res = call_swift_core(build_swift_context(user_id, {"command": "plan"}))
                self._send_json(res)
                return

            if path == "/api/v1/tasks":
                self._send_json(service.repo.create_task(
                    user_id,
                    title=body.get("title", ""),
                    description=body.get("description", ""),
                    priority=body.get("priority", "medium"),
                    due_date=body.get("due_date"),
                    project_id=body.get("project_id"),
                ))
            elif path == "/api/v1/notes":
                self._send_json(service.repo.create_note(
                    user_id,
                    title=body.get("title", ""),
                    body=body.get("body_markdown", ""),
                    category=body.get("category", "personal"),
                    tags=body.get("tags", []),
                ))
            elif path == "/api/v1/projects":
                self._send_json(service.repo.create_project(
                    user_id,
                    name=body.get("name", ""),
                    objective=body.get("objective", ""),
                    deadline=body.get("deadline"),
                ))
            elif path == "/api/v1/calendar/events":
                self._send_json(service.repo.create_event(
                    user_id,
                    title=body.get("title", ""),
                    start_date=body.get("start_date", ""),
                    end_date=body.get("end_date", ""),
                    location=body.get("location"),
                    is_meeting=bool(body.get("is_meeting", False)),
                ))
            elif path == "/api/v1/memory":
                self._send_json(service.repo.create_memory(
                    user_id,
                    content=body.get("content", ""),
                    category=body.get("category", "other"),
                    source_kind=body.get("source_kind", "userManualEntry"),
                    sensitivity=body.get("sensitivity", "normal"),
                    approval_status=body.get("approval_status", "approved"),
                ))
            elif path == "/api/v1/journal":
                entry = {
                    "date": body.get("date") or "Hari Ini",
                    "main_goals": body.get("main_goals", ""),
                    "evening_reflection": body.get("evening_reflection", ""),
                    "mood": body.get("mood"),
                }
                SESSION_JOURNALS.setdefault(user_id, []).insert(0, entry)
                service.repo.create_note(user_id, title=f"Journal {entry['date']}", body=f"{entry['main_goals']}\n{entry['evening_reflection']}", category="journal", tags=["journal"])
                self._send_json(entry)
            elif path == "/api/v1/preferences":
                prefs = SESSION_PREFS.setdefault(user_id, {})
                for k in ("display_name", "language", "personality", "routing_mode", "auto_execute_low_risk", "confirm_medium_risk", "auto_memory_writes"):
                    if k in body:
                        prefs[k] = body[k]
                self._send_json(prefs)
            elif path == "/api/v1/seed-sample":
                self._send_json(seed_labeled_sample_data(user_id))
            elif path == "/api/v1/integrations/connect":
                self._send_json(service.connect_integration(user_id, body.get("provider", "")))
            else:
                self._send_json({"error": "Not found"}, status=404)
        except AuthError as exc:
            self._send_json({"error": {"code": "auth_error", "message": exc.message}}, status=exc.status_code)
        except RateLimitError as exc:
            self._send_json({"error": {"code": "rate_limited", "message": exc.message}}, status=exc.status_code)
        except ValueError as exc:
            self._send_json({"error": {"code": "validation_error", "message": str(exc)}}, status=422)
        except Exception as exc:
            self._send_json({"error": {"code": "internal_error", "message": str(exc)}}, status=500)

    def do_PATCH(self) -> None:
        path = urlparse(self.path).path
        try:
            user_id = self._auth()
            body = self._read_json()
            parts = path.strip("/").split("/")
            if len(parts) == 4 and parts[:3] == ["api", "v1", "tasks"]:
                res = service.repo.update_task(user_id, parts[3], body)
            elif len(parts) == 4 and parts[:3] == ["api", "v1", "memory"]:
                res = service.repo.update_memory(user_id, parts[3], body)
            elif len(parts) == 4 and parts[:3] == ["api", "v1", "notes"]:
                res = service.repo.update_note(user_id, parts[3], body)
            elif len(parts) == 5 and parts[:4] == ["api", "v1", "calendar", "events"]:
                res = service.repo.update_event(user_id, parts[4], body)
            else:
                self._send_json({"error": "Not found"}, status=404)
                return
            if not res:
                self._send_json({"error": "Resource not found"}, status=404)
                return
            self._send_json(res)
        except AuthError as exc:
            self._send_json({"error": {"code": "auth_error", "message": exc.message}}, status=exc.status_code)

    def do_DELETE(self) -> None:
        path = urlparse(self.path).path
        try:
            user_id = self._auth()
            parts = path.strip("/").split("/")
            ok = False
            if len(parts) == 4 and parts[:3] == ["api", "v1", "tasks"]:
                ok = service.repo.delete_task(user_id, parts[3])
            elif len(parts) == 4 and parts[:3] == ["api", "v1", "memory"]:
                ok = service.repo.delete_memory(user_id, parts[3])
            elif len(parts) == 4 and parts[:3] == ["api", "v1", "notes"]:
                ok = service.repo.delete_note(user_id, parts[3])
            if not ok:
                self._send_json({"error": "Not found"}, status=404)
                return
            self._send_json({"status": "deleted"})
        except AuthError as exc:
            self._send_json({"error": {"code": "auth_error", "message": exc.message}}, status=exc.status_code)


def main() -> None:
    port = int(os.getenv("PORT", "8000"))
    server = ThreadingHTTPServer(("127.0.0.1", port), DayNoteHTTPHandler)
    print(f"DAYNOTE AI Live Server running at http://127.0.0.1:{port} (Swift Bridge: {SWIFT_BRIDGE_BIN})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
