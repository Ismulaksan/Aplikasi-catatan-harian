from __future__ import annotations

from typing import Any, Dict, List, Optional

from .security import AuthError, RateLimitError
from .services import DayNoteBackendService

service = DayNoteBackendService()

try:
    from fastapi import Depends, FastAPI, Header, HTTPException, Query
    from fastapi.responses import JSONResponse
    from pydantic import BaseModel, Field

    app = FastAPI(
        title="DAYNOTE AI Backend API",
        version="1.0.0",
        description="Modular, privacy-first, multi-provider AI backend for DAYNOTE AI iOS.",
    )

    # MARK: Structured Error Handlers

    @app.exception_handler(AuthError)
    async def auth_error_handler(_, exc: AuthError):
        return JSONResponse(status_code=exc.status_code, content={"error": {"code": "auth_error", "message": exc.message}})

    @app.exception_handler(RateLimitError)
    async def rate_limit_handler(_, exc: RateLimitError):
        return JSONResponse(status_code=exc.status_code, content={"error": {"code": "rate_limited", "message": exc.message}})

    @app.exception_handler(ValueError)
    async def value_error_handler(_, exc: ValueError):
        return JSONResponse(status_code=422, content={"error": {"code": "validation_error", "message": str(exc)}})

    def current_user(authorization: Optional[str] = Header(default=None)) -> str:
        return service.authenticate(authorization)

    # MARK: Request Schemas

    class SignUpBody(BaseModel):
        email: str
        password: str = Field(min_length=8)
        display_name: str = ""

    class SignInBody(BaseModel):
        email: str = ""
        password: Optional[str] = None
        display_name: str = ""
        apple_identity_token: Optional[str] = None

    class RefreshBody(BaseModel):
        refresh_token: str

    class ChatBody(BaseModel):
        message: str = Field(min_length=1, max_length=12000)
        language: str = "id"
        personality: str = "adaptive"
        system_prompt: Optional[str] = None
        conversation_id: Optional[str] = None
        allowed_memory_summaries: Optional[List[str]] = None

    class ExecuteToolBody(BaseModel):
        tool_name: str
        parameters: Dict[str, Any] = Field(default_factory=dict)
        user_approved: bool = False
        touches_external: bool = False

    class SummarizeBody(BaseModel):
        text: str = Field(min_length=1)
        language: str = "id"

    class PlanBody(BaseModel):
        horizon: str = "daily"

    class SearchBody(BaseModel):
        query: str = Field(min_length=1)
        limit: int = Field(default=5, ge=1, le=20)

    class MemoryCreateBody(BaseModel):
        content: str = Field(min_length=1)
        category: str = "other"
        source_kind: str = "userStatement"
        sensitivity: str = "normal"
        approval_status: str = "pending"

    class NoteCreateBody(BaseModel):
        title: str = ""
        body_markdown: str = ""
        category: str = "personal"
        tags: List[str] = Field(default_factory=list)

    class TaskCreateBody(BaseModel):
        title: str = Field(min_length=1)
        description: str = ""
        priority: str = "medium"
        due_date: Optional[str] = None
        project_id: Optional[str] = None

    class ProjectCreateBody(BaseModel):
        name: str = Field(min_length=1)
        objective: str = ""
        deadline: Optional[str] = None

    class EventCreateBody(BaseModel):
        title: str = Field(min_length=1)
        start_date: str
        end_date: str
        location: Optional[str] = None
        is_meeting: bool = False

    class IntegrationConnectBody(BaseModel):
        provider: str

    # MARK: Health

    @app.get("/health")
    def health():
        return {
            "status": "ok",
            "version": "1.0.0",
            "auth_provider": service.auth_provider_name,
            "configured_ai_providers": service.gateway.available_providers(),
        }

    # MARK: AUTH (/api/v1/auth/*)

    @app.post("/api/v1/auth/sign-up")
    def auth_sign_up(body: SignUpBody):
        return service.sign_up(email=body.email, password=body.password, display_name=body.display_name)

    @app.post("/api/v1/auth/sign-in")
    def auth_sign_in(body: SignInBody):
        return service.sign_in(
            email=body.email,
            display_name=body.display_name,
            password=body.password,
            apple_identity_token=body.apple_identity_token,
        )

    @app.get("/api/v1/auth/me")
    def auth_me(authorization: Optional[str] = Header(default=None)):
        return service.get_current_user_profile(authorization)

    @app.post("/api/v1/auth/refresh")
    def auth_refresh(body: RefreshBody):
        return service.refresh(body.refresh_token)

    @app.post("/api/v1/auth/sign-out")
    def auth_sign_out(authorization: Optional[str] = Header(default=None)):
        return service.sign_out(authorization)

    # MARK: AI (/api/v1/ai/*)

    @app.post("/api/v1/ai/chat")
    def ai_chat(body: ChatBody, user_id: str = Depends(current_user)):
        return service.ai_chat(user_id, body.model_dump())

    @app.post("/api/v1/ai/execute")
    def ai_execute(body: ExecuteToolBody, user_id: str = Depends(current_user)):
        return service.ai_execute(user_id, body.model_dump())

    @app.post("/api/v1/ai/summarize")
    def ai_summarize(body: SummarizeBody, user_id: str = Depends(current_user)):
        return service.ai_summarize(user_id, body.text, body.language)

    @app.post("/api/v1/ai/plan")
    def ai_plan(body: PlanBody, user_id: str = Depends(current_user)):
        return service.ai_plan(user_id, body.horizon)

    @app.post("/api/v1/ai/search")
    def ai_search(body: SearchBody, user_id: str = Depends(current_user)):
        return service.ai_search(user_id, body.query, body.limit)

    # MARK: MEMORY (/api/v1/memory)

    @app.get("/api/v1/memory")
    def get_memory(approved_only: bool = Query(default=False), user_id: str = Depends(current_user)):
        return {"items": service.repo.list_memories(user_id, approved_only=approved_only)}

    @app.post("/api/v1/memory")
    def post_memory(body: MemoryCreateBody, user_id: str = Depends(current_user)):
        return service.repo.create_memory(user_id, **body.model_dump())

    @app.patch("/api/v1/memory/{memory_id}")
    def patch_memory(memory_id: str, updates: Dict[str, Any], user_id: str = Depends(current_user)):
        res = service.repo.update_memory(user_id, memory_id, updates)
        if not res:
            raise HTTPException(status_code=404, detail="Memory not found")
        return res

    @app.delete("/api/v1/memory/{memory_id}")
    def delete_memory(memory_id: str, user_id: str = Depends(current_user)):
        if not service.repo.delete_memory(user_id, memory_id):
            raise HTTPException(status_code=404, detail="Memory not found")
        return {"status": "deleted", "id": memory_id}

    # MARK: NOTES (/api/v1/notes)

    @app.get("/api/v1/notes")
    def get_notes(user_id: str = Depends(current_user)):
        return {"items": service.repo.list_notes(user_id)}

    @app.post("/api/v1/notes")
    def post_note(body: NoteCreateBody, user_id: str = Depends(current_user)):
        return service.repo.create_note(user_id, body.title, body.body_markdown, body.category, body.tags)

    @app.patch("/api/v1/notes/{note_id}")
    def patch_note(note_id: str, updates: Dict[str, Any], user_id: str = Depends(current_user)):
        res = service.repo.update_note(user_id, note_id, updates)
        if not res:
            raise HTTPException(status_code=404, detail="Note not found")
        return res

    @app.delete("/api/v1/notes/{note_id}")
    def delete_note(note_id: str, user_id: str = Depends(current_user)):
        if not service.repo.delete_note(user_id, note_id):
            raise HTTPException(status_code=404, detail="Note not found")
        return {"status": "deleted", "id": note_id}

    # MARK: TASKS (/api/v1/tasks)

    @app.get("/api/v1/tasks")
    def get_tasks(user_id: str = Depends(current_user)):
        return {"items": service.repo.list_tasks(user_id)}

    @app.post("/api/v1/tasks")
    def post_task(body: TaskCreateBody, user_id: str = Depends(current_user)):
        return service.repo.create_task(user_id, **body.model_dump())

    @app.patch("/api/v1/tasks/{task_id}")
    def patch_task(task_id: str, updates: Dict[str, Any], user_id: str = Depends(current_user)):
        res = service.repo.update_task(user_id, task_id, updates)
        if not res:
            raise HTTPException(status_code=404, detail="Task not found")
        return res

    @app.delete("/api/v1/tasks/{task_id}")
    def delete_task(task_id: str, user_id: str = Depends(current_user)):
        if not service.repo.delete_task(user_id, task_id):
            raise HTTPException(status_code=404, detail="Task not found")
        return {"status": "deleted", "id": task_id}

    # MARK: CALENDAR (/api/v1/calendar*)

    @app.get("/api/v1/calendar")
    def get_calendar(user_id: str = Depends(current_user)):
        return {"items": service.repo.list_events(user_id)}

    @app.post("/api/v1/calendar/events")
    def post_calendar_event(body: EventCreateBody, user_id: str = Depends(current_user)):
        return service.repo.create_event(user_id, **body.model_dump())

    @app.patch("/api/v1/calendar/events/{event_id}")
    def patch_calendar_event(event_id: str, updates: Dict[str, Any], user_id: str = Depends(current_user)):
        res = service.repo.update_event(user_id, event_id, updates)
        if not res:
            raise HTTPException(status_code=404, detail="Event not found")
        return res

    # MARK: PROJECTS (/api/v1/projects)

    @app.get("/api/v1/projects")
    def get_projects(user_id: str = Depends(current_user)):
        return {"items": service.repo.list_projects(user_id)}

    @app.post("/api/v1/projects")
    def post_project(body: ProjectCreateBody, user_id: str = Depends(current_user)):
        return service.repo.create_project(user_id, **body.model_dump())

    @app.patch("/api/v1/projects/{project_id}")
    def patch_project(project_id: str, updates: Dict[str, Any], user_id: str = Depends(current_user)):
        res = service.repo.update_project(user_id, project_id, updates)
        if not res:
            raise HTTPException(status_code=404, detail="Project not found")
        return res

    # MARK: REPORTS (/api/v1/reports/*)

    @app.get("/api/v1/reports/daily")
    def daily_report(user_id: str = Depends(current_user)):
        return service.report(user_id, "daily")

    @app.get("/api/v1/reports/weekly")
    def weekly_report(user_id: str = Depends(current_user)):
        return service.report(user_id, "weekly")

    @app.get("/api/v1/reports/monthly")
    def monthly_report(user_id: str = Depends(current_user)):
        return service.report(user_id, "monthly")

    # MARK: INTEGRATIONS (/api/v1/integrations*)

    @app.get("/api/v1/integrations")
    def get_integrations(user_id: str = Depends(current_user)):
        return {"items": service.repo.list_integrations(user_id)}

    @app.post("/api/v1/integrations/connect")
    def connect_integration(body: IntegrationConnectBody, user_id: str = Depends(current_user)):
        return service.connect_integration(user_id, body.provider)

    @app.delete("/api/v1/integrations/{integration_id}")
    def delete_integration(integration_id: str, user_id: str = Depends(current_user)):
        if not service.repo.delete_integration(user_id, integration_id):
            raise HTTPException(status_code=404, detail="Integration not found")
        return {"status": "disconnected", "id": integration_id}

except ImportError:
    # FastAPI not installed in minimal local environment; core `service` remains importable & testable.
    app = None
