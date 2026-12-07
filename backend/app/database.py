from __future__ import annotations

import math
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional


def utcnow_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _tokenize(text: str) -> List[str]:
    return [t for t in re.findall(r"[a-z0-9]+", text.lower()) if len(t) > 1]


class DayNoteRepository:
    """
    User-isolated data repository implementing all core entities from 001_initial_schema.sql.
    Uses an in-process store for local development/testing and mirrors the exact PostgreSQL
    + pgvector schema so PostgreSQL asyncpg adapters drop in seamlessly.
    """

    def __init__(self) -> None:
        self.users: Dict[str, Dict[str, Any]] = {}
        self.notes: Dict[str, Dict[str, Any]] = {}
        self.tasks: Dict[str, Dict[str, Any]] = {}
        self.projects: Dict[str, Dict[str, Any]] = {}
        self.events: Dict[str, Dict[str, Any]] = {}
        self.memories: Dict[str, Dict[str, Any]] = {}
        self.knowledge_chunks: Dict[str, Dict[str, Any]] = {}
        self.action_logs: List[Dict[str, Any]] = []
        self.integrations: Dict[str, Dict[str, Any]] = {}

    # MARK: Users

    def upsert_user(self, email: str, display_name: str = "") -> Dict[str, Any]:
        normalized = email.strip().lower()
        for u in self.users.values():
            if u["email"] == normalized:
                if display_name:
                    u["display_name"] = display_name
                    u["updated_at"] = utcnow_iso()
                return u
        uid = str(uuid.uuid4())
        now = utcnow_iso()
        user = {"id": uid, "email": normalized, "display_name": display_name, "created_at": now, "updated_at": now}
        self.users[uid] = user
        return user

    # MARK: Notes

    def list_notes(self, user_id: str) -> List[Dict[str, Any]]:
        return [n for n in self.notes.values() if n["user_id"] == user_id]

    def create_note(self, user_id: str, title: str, body: str, category: str = "personal", tags: Optional[List[str]] = None) -> Dict[str, Any]:
        nid = str(uuid.uuid4())
        now = utcnow_iso()
        note = {
            "id": nid,
            "user_id": user_id,
            "title": title.strip() or body.strip()[:48],
            "body_markdown": body,
            "category": category,
            "tags": tags or [],
            "version": 1,
            "created_at": now,
            "updated_at": now,
        }
        self.notes[nid] = note
        self._reindex_chunk(user_id, nid, "note", note["title"], now, f"{note['title']}\n{body}")
        return note

    def update_note(self, user_id: str, note_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        note = self.notes.get(note_id)
        if not note or note["user_id"] != user_id:
            return None
        for k in ("title", "body_markdown", "category", "tags", "is_pinned"):
            if k in updates and updates[k] is not None:
                note[k] = updates[k]
        note["version"] += 1
        note["updated_at"] = utcnow_iso()
        self._reindex_chunk(user_id, note_id, "note", note["title"], note["updated_at"], f"{note['title']}\n{note['body_markdown']}")
        return note

    def delete_note(self, user_id: str, note_id: str) -> bool:
        note = self.notes.get(note_id)
        if not note or note["user_id"] != user_id:
            return False
        del self.notes[note_id]
        self._purge_chunks(user_id, note_id)
        return True

    # MARK: Tasks

    def list_tasks(self, user_id: str) -> List[Dict[str, Any]]:
        return [t for t in self.tasks.values() if t["user_id"] == user_id]

    def create_task(
        self,
        user_id: str,
        title: str,
        description: str = "",
        priority: str = "medium",
        due_date: Optional[str] = None,
        project_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        tid = str(uuid.uuid4())
        now = utcnow_iso()
        task = {
            "id": tid,
            "user_id": user_id,
            "title": title.strip(),
            "description": description,
            "priority": priority,
            "status": "notStarted",
            "due_date": due_date,
            "project_id": project_id,
            "completed_at": None,
            "version": 1,
            "created_at": now,
            "updated_at": now,
        }
        self.tasks[tid] = task
        return task

    def update_task(self, user_id: str, task_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        task = self.tasks.get(task_id)
        if not task or task["user_id"] != user_id:
            return None
        for k in ("title", "description", "priority", "status", "due_date", "project_id"):
            if k in updates and updates[k] is not None:
                task[k] = updates[k]
        if task["status"] == "completed" and not task["completed_at"]:
            task["completed_at"] = utcnow_iso()
        elif task["status"] != "completed":
            task["completed_at"] = None
        task["version"] += 1
        task["updated_at"] = utcnow_iso()
        return task

    def delete_task(self, user_id: str, task_id: str) -> bool:
        task = self.tasks.get(task_id)
        if not task or task["user_id"] != user_id:
            return False
        del self.tasks[task_id]
        return True

    # MARK: Projects

    def list_projects(self, user_id: str) -> List[Dict[str, Any]]:
        return [p for p in self.projects.values() if p["user_id"] == user_id]

    def create_project(self, user_id: str, name: str, objective: str = "", deadline: Optional[str] = None) -> Dict[str, Any]:
        pid = str(uuid.uuid4())
        now = utcnow_iso()
        proj = {
            "id": pid,
            "user_id": user_id,
            "name": name.strip(),
            "objective": objective,
            "deadline": deadline,
            "status": "active",
            "created_at": now,
            "updated_at": now,
        }
        self.projects[pid] = proj
        return proj

    def update_project(self, user_id: str, project_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        proj = self.projects.get(project_id)
        if not proj or proj["user_id"] != user_id:
            return None
        for k in ("name", "objective", "deadline", "status"):
            if k in updates and updates[k] is not None:
                proj[k] = updates[k]
        proj["updated_at"] = utcnow_iso()
        return proj

    # MARK: Calendar

    def list_events(self, user_id: str) -> List[Dict[str, Any]]:
        return [e for e in self.events.values() if e["user_id"] == user_id]

    def create_event(self, user_id: str, title: str, start_date: str, end_date: str, location: Optional[str] = None, is_meeting: bool = False) -> Dict[str, Any]:
        eid = str(uuid.uuid4())
        now = utcnow_iso()
        ev = {
            "id": eid,
            "user_id": user_id,
            "title": title.strip(),
            "start_date": start_date,
            "end_date": end_date,
            "location": location,
            "is_meeting": is_meeting,
            "source": "internalAgenda",
            "created_at": now,
            "updated_at": now,
        }
        self.events[eid] = ev
        return ev

    def update_event(self, user_id: str, event_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        ev = self.events.get(event_id)
        if not ev or ev["user_id"] != user_id:
            return None
        for k in ("title", "start_date", "end_date", "location", "is_meeting"):
            if k in updates and updates[k] is not None:
                ev[k] = updates[k]
        ev["updated_at"] = utcnow_iso()
        return ev

    # MARK: Personal Memory (with cascade search index purge)

    def list_memories(self, user_id: str, approved_only: bool = False) -> List[Dict[str, Any]]:
        items = [m for m in self.memories.values() if m["user_id"] == user_id]
        if approved_only:
            items = [m for m in items if m["approval_status"] == "approved"]
        return items

    def create_memory(
        self,
        user_id: str,
        content: str,
        category: str = "other",
        source_kind: str = "userStatement",
        sensitivity: str = "normal",
        approval_status: str = "pending",
    ) -> Dict[str, Any]:
        # Spec §6.5: sensitive or inferred memories always start pending
        if sensitivity in ("sensitive", "highlySensitive") or source_kind == "inferred":
            approval_status = "pending"
        mid = str(uuid.uuid4())
        now = utcnow_iso()
        mem = {
            "id": mid,
            "user_id": user_id,
            "content": content.strip(),
            "category": category,
            "source_kind": source_kind,
            "sensitivity": sensitivity,
            "approval_status": approval_status,
            "confidence": 0.65 if source_kind == "inferred" else 0.95,
            "created_at": now,
            "updated_at": now,
        }
        self.memories[mid] = mem
        if approval_status == "approved":
            self._reindex_chunk(user_id, mid, "memory", f"Memory ({category})", now, mem["content"])
        return mem

    def update_memory(self, user_id: str, memory_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        mem = self.memories.get(memory_id)
        if not mem or mem["user_id"] != user_id:
            return None
        for k in ("content", "category", "approval_status", "sensitivity"):
            if k in updates and updates[k] is not None:
                mem[k] = updates[k]
        mem["updated_at"] = utcnow_iso()
        if mem["approval_status"] == "approved":
            self._reindex_chunk(user_id, memory_id, "memory", f"Memory ({mem['category']})", mem["updated_at"], mem["content"])
        else:
            self._purge_chunks(user_id, memory_id)
        return mem

    def delete_memory(self, user_id: str, memory_id: str) -> bool:
        mem = self.memories.get(memory_id)
        if not mem or mem["user_id"] != user_id:
            return False
        del self.memories[memory_id]
        # Spec §6.5: Deletion must purge search index chunks too!
        self._purge_chunks(user_id, memory_id)
        return True

    # MARK: Knowledge Chunks & BM25 Retrieval

    def _reindex_chunk(self, user_id: str, source_id: str, source_type: str, title: str, date_iso: str, text: str) -> None:
        self._purge_chunks(user_id, source_id)
        cid = str(uuid.uuid4())
        self.knowledge_chunks[cid] = {
            "id": cid,
            "user_id": user_id,
            "source_id": source_id,
            "source_type": source_type,
            "source_title": title,
            "source_date": date_iso,
            "content_text": text,
        }

    def _purge_chunks(self, user_id: str, source_id: str) -> None:
        to_delete = [cid for cid, c in self.knowledge_chunks.items() if c["user_id"] == user_id and c["source_id"] == source_id]
        for cid in to_delete:
            del self.knowledge_chunks[cid]

    def search_knowledge(self, user_id: str, query: str, limit: int = 5) -> List[Dict[str, Any]]:
        q_tokens = _tokenize(query)
        user_chunks = [c for c in self.knowledge_chunks.values() if c["user_id"] == user_id]
        if not q_tokens or not user_chunks:
            return []
        scored = []
        n = float(len(user_chunks))
        df: Dict[str, int] = {}
        chunk_tokens = []
        for c in user_chunks:
            toks = _tokenize(f"{c['source_title']} {c['content_text']}")
            chunk_tokens.append(toks)
            for t in set(toks):
                df[t] = df.get(t, 0) + 1
        avgdl = max(1.0, sum(len(t) for t in chunk_tokens) / n)
        for c, toks in zip(user_chunks, chunk_tokens):
            tf: Dict[str, int] = {}
            for t in toks:
                tf[t] = tf.get(t, 0) + 1
            score = 0.0
            for q in q_tokens:
                freq = tf.get(q, 0)
                if freq == 0:
                    continue
                idf = math.log((n - df.get(q, 0) + 0.5) / (df.get(q, 0) + 0.5) + 1.0)
                score += idf * ((freq * 2.5) / (freq + 1.5 * (0.25 + 0.75 * len(toks) / avgdl)))
            if score > 0:
                scored.append({
                    "source_id": c["source_id"],
                    "source_type": c["source_type"],
                    "source_title": c["source_title"],
                    "source_date": c["source_date"],
                    "excerpt": c["content_text"][:220],
                    "score": round(score, 4),
                })
        scored.sort(key=lambda x: x["score"], reverse=True)
        return scored[:limit]

    # MARK: Audit Logs & Integrations

    def record_action_log(self, entry: Dict[str, Any]) -> None:
        self.action_logs.append(entry)

    def list_action_logs(self, user_id: str) -> List[Dict[str, Any]]:
        return [l for l in self.action_logs if l["user_id"] == user_id]

    def list_integrations(self, user_id: str) -> List[Dict[str, Any]]:
        return [i for i in self.integrations.values() if i["user_id"] == user_id]

    def upsert_integration(self, user_id: str, provider: str, status: str, note: str = "") -> Dict[str, Any]:
        for existing in self.integrations.values():
            if existing["user_id"] == user_id and existing["provider"] == provider:
                existing["status"] = status
                existing["note"] = note
                existing["updated_at"] = utcnow_iso()
                return existing
        iid = str(uuid.uuid4())
        now = utcnow_iso()
        rec = {"id": iid, "user_id": user_id, "provider": provider, "status": status, "note": note, "created_at": now, "updated_at": now}
        self.integrations[iid] = rec
        return rec

    def delete_integration(self, user_id: str, integration_id: str) -> bool:
        rec = self.integrations.get(integration_id)
        if not rec or rec["user_id"] != user_id:
            return False
        del self.integrations[integration_id]
        return True
