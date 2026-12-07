from __future__ import annotations

import uuid
from typing import Any, Dict, List, Optional

from ..database import DayNoteRepository, utcnow_iso
from .providers import ModelGateway

# Immutable server-side Balanced Autonomy risk classification (spec §8.1 & §26).
TOOL_BASE_RISK: Dict[str, str] = {
    "create_note": "low",
    "update_note": "low",
    "search_notes": "low",
    "create_task": "low",
    "complete_task": "low",
    "create_reminder": "low",
    "create_journal": "low",
    "create_project": "low",
    "search_calendar_events": "low",
    "summarize_documents": "low",
    "generate_daily_report": "low",
    "generate_weekly_report": "low",
    "create_writing_draft": "low",
    "update_task": "medium",
    "reschedule_calendar_event": "medium",
    "bulk_update_tasks": "medium",
    "save_memory_fact": "medium",
    "delete_data_permanently": "high",
    "send_email": "high",
    "send_external_message": "high",
    "share_document": "high",
    "modify_external_calendar_event": "high",
    "execute_transaction": "high",
}


class BackendOrchestrator:
    """Server-side Multi-Agent Orchestrator, Balanced Autonomy Guard & Tool Executor."""

    def __init__(self, repo: DayNoteRepository, gateway: ModelGateway):
        self.repo = repo
        self.gateway = gateway

    def chat(
        self,
        user_id: str,
        message: str,
        language: str = "id",
        personality: str = "adaptive",
        system_prompt: Optional[str] = None,
        allowed_memory_summaries: Optional[List[str]] = None,
    ) -> Dict[str, Any]:
        citations = self.repo.search_knowledge(user_id, message, limit=4)
        approved_memories = self.repo.list_memories(user_id, approved_only=True)
        # Never expose sensitive memories to external model providers
        safe_mem = [m["content"] for m in approved_memories if m["sensitivity"] not in ("sensitive", "highlySensitive")]
        if allowed_memory_summaries:
            safe_mem.extend(allowed_memory_summaries)

        grounded_lines: List[str] = []
        if citations:
            header = "Sumber relevan dari arsip Anda:" if language == "id" else "Relevant sources from your archive:"
            grounded_lines.append(header)
            for c in citations:
                grounded_lines.append(f"- [{c['source_title']} — {c['source_date'][:10]}]: {c['excerpt']}")
        else:
            open_tasks = [t for t in self.repo.list_tasks(user_id) if t["status"] in ("notStarted", "inProgress", "overdue")]
            if language == "id":
                grounded_lines.append(
                    f"Tercatat {len(open_tasks)} tugas terbuka di akun Anda. (Tidak ada penyedia LLM cloud terkonfigurasi di server; respons berbasis data aktual Anda.)"
                )
            else:
                grounded_lines.append(
                    f"You currently have {len(open_tasks)} open task(s). (No external cloud LLM provider API key is configured on the server; grounded response from your actual records.)"
                )

        fallback_text = "\n".join(grounded_lines)
        effective_system = system_prompt or (
            f"You are DAYNOTE AI ({personality} mode, language={language}). "
            "Use ONLY factual user records provided. Never fabricate schedules, citations, or completed actions. "
            f"Authorized memories: {safe_mem[:8]}"
        )
        completion = self.gateway.complete(effective_system, message, grounded_fallback=fallback_text)
        return {
            "reply": completion.reply,
            "provider": completion.provider,
            "model": completion.model,
            "is_fallback": completion.is_fallback,
            "citations": citations,
        }

    def execute_tool(
        self,
        user_id: str,
        tool_name: str,
        parameters: Dict[str, Any],
        user_approved: bool = False,
        touches_external: bool = False,
    ) -> Dict[str, Any]:
        action_id = str(uuid.uuid4())
        risk = TOOL_BASE_RISK.get(tool_name, "high")
        if touches_external:
            risk = "high"

        # Non-bypassable server-side safety floor for high-risk actions (spec §8.1 & §26)
        if risk == "high" and not user_approved:
            entry = self._audit(action_id, user_id, tool_name, risk, "awaitingApproval", parameters, "Explicit user approval required for high-risk action.")
            return {"action_id": action_id, "risk_level": risk, "status": "awaitingApproval", "result": entry["result_summary"]}

        if tool_name == "create_note":
            title = str(parameters.get("title", "")).strip()
            body = str(parameters.get("body", "")).strip()
            if not title and not body:
                return self._fail(action_id, user_id, tool_name, risk, parameters, "Missing title or body.")
            note = self.repo.create_note(user_id, title=title, body=body or title)
            self._audit(action_id, user_id, tool_name, risk, "succeeded", parameters, f"Created note {note['id']}")
            return {"action_id": action_id, "risk_level": risk, "status": "succeeded", "resource": note}

        if tool_name == "create_task":
            title = str(parameters.get("title", "")).strip()
            if not title:
                return self._fail(action_id, user_id, tool_name, risk, parameters, "Missing task title.")
            task = self.repo.create_task(
                user_id,
                title=title,
                priority=str(parameters.get("priority", "medium")),
                due_date=parameters.get("due_date"),
            )
            self._audit(action_id, user_id, tool_name, risk, "succeeded", parameters, f"Created task {task['id']}")
            return {"action_id": action_id, "risk_level": risk, "status": "succeeded", "resource": task}

        if tool_name == "complete_task":
            task_id = str(parameters.get("task_id", ""))
            updated = self.repo.update_task(user_id, task_id, {"status": "completed"})
            if not updated:
                return self._fail(action_id, user_id, tool_name, risk, parameters, "Task not found.")
            self._audit(action_id, user_id, tool_name, risk, "succeeded", parameters, f"Completed task {task_id}")
            return {"action_id": action_id, "risk_level": risk, "status": "succeeded", "resource": updated}

        if tool_name == "delete_data_permanently":
            target_id = str(parameters.get("target_id", ""))
            target_type = str(parameters.get("target_type", "memory"))
            deleted = self.repo.delete_memory(user_id, target_id) if target_type == "memory" else self.repo.delete_note(user_id, target_id)
            if not deleted:
                return self._fail(action_id, user_id, tool_name, risk, parameters, "Target record not found.")
            self._audit(action_id, user_id, tool_name, risk, "succeeded", parameters, f"Deleted {target_type} {target_id}")
            return {"action_id": action_id, "risk_level": risk, "status": "succeeded", "deleted_id": target_id}

        if tool_name in ("send_email", "send_external_message", "share_document"):
            return self._fail(
                action_id,
                user_id,
                tool_name,
                risk,
                parameters,
                "External integration is Not Connected. Configure OAuth provider first.",
            )

        return self._fail(action_id, user_id, tool_name, risk, parameters, f"Unsupported tool: {tool_name}")

    def _fail(self, action_id: str, user_id: str, tool: str, risk: str, params: Dict[str, Any], error: str) -> Dict[str, Any]:
        self._audit(action_id, user_id, tool, risk, "failed", params, error)
        return {"action_id": action_id, "risk_level": risk, "status": "failed", "error": error}

    def _audit(self, action_id: str, user_id: str, tool: str, risk: str, status: str, params: Dict[str, Any], summary: str) -> Dict[str, Any]:
        entry = {
            "id": str(uuid.uuid4()),
            "action_id": action_id,
            "user_id": user_id,
            "tool_name": tool,
            "risk_level": risk,
            "execution_status": status,
            "parameters": params,
            "result_summary": summary,
            "timestamp": utcnow_iso(),
        }
        self.repo.record_action_log(entry)
        return entry
