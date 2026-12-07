-- DAYNOTE AI — Supabase Auth, 21-Entity Schema, pgvector & Production RLS Migration
-- Follows Supabase Postgres Best Practices & 2025/2026 Security Checklist:
--   • User identity anchored directly to auth.users(id) ON DELETE CASCADE
--   • Private schema trigger (SECURITY DEFINER + search_path = '' + revoked PUBLIC execute)
--   • RLS enabled & forced on EVERY table in exposed `public` schema
--   • Per-operation policies using `TO authenticated` (never deprecated `auth.role()`)
--   • `(select auth.uid()) = user_id` cached subquery pattern (5-10x faster RLS)
--   • UPDATE policies enforce BOTH `USING` and `WITH CHECK` (prevents user_id reassignment / BOLA)
--   • Never reads untrusted `user_metadata` for authorization
--   • Explicit least-privilege GRANTs for `authenticated` and REVOKE from `anon`/`PUBLIC`
--   • Explicit indexes on every Foreign Key and RLS ownership column

CREATE SCHEMA IF NOT EXISTS private;
CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS "vector" WITH SCHEMA extensions;

-- Restrict default public access
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;

-- 1. Users (mirrors auth.users for app profile linkage; PK = auth.users.id)
CREATE TABLE IF NOT EXISTS public.users (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    apple_user_identifier TEXT UNIQUE,
    email TEXT,
    display_name TEXT NOT NULL DEFAULT '',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. UserProfiles
CREATE TABLE IF NOT EXISTS public.user_profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    full_name TEXT NOT NULL DEFAULT '',
    role_title TEXT NOT NULL DEFAULT '',
    organization TEXT NOT NULL DEFAULT '',
    bio_summary TEXT NOT NULL DEFAULT '',
    primary_goals JSONB NOT NULL DEFAULT '[]'::jsonb,
    work_start_hour SMALLINT NOT NULL DEFAULT 9 CHECK (work_start_hour BETWEEN 0 AND 23),
    work_end_hour SMALLINT NOT NULL DEFAULT 17 CHECK (work_end_hour BETWEEN 1 AND 24),
    break_start_hour SMALLINT NOT NULL DEFAULT 12 CHECK (break_start_hour BETWEEN 0 AND 23),
    break_duration_minutes SMALLINT NOT NULL DEFAULT 60,
    timezone TEXT NOT NULL DEFAULT 'Asia/Jakarta',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. UserPreferences
CREATE TABLE IF NOT EXISTS public.user_preferences (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    theme_mode TEXT NOT NULL DEFAULT 'system' CHECK (theme_mode IN ('system', 'light', 'dark')),
    personality_mode TEXT NOT NULL DEFAULT 'adaptive' CHECK (personality_mode IN ('adaptive', 'professional', 'friendly', 'strategic', 'academic', 'concise')),
    language_preference TEXT NOT NULL DEFAULT 'automatic' CHECK (language_preference IN ('automatic', 'indonesian', 'english')),
    default_language TEXT NOT NULL DEFAULT 'id' CHECK (default_language IN ('id', 'en')),
    routing_mode TEXT NOT NULL DEFAULT 'hybridAuto' CHECK (routing_mode IN ('hybridAuto', 'localOnly', 'cloudPreferred')),
    cloud_ai_processing_consented BOOLEAN NOT NULL DEFAULT FALSE,
    cloud_sync_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    voice_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    voice_speaking_rate DOUBLE PRECISION NOT NULL DEFAULT 0.5,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. AutonomyRules (High-risk approval locked TRUE at DB constraint level)
CREATE TABLE IF NOT EXISTS public.autonomy_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    auto_execute_low_risk BOOLEAN NOT NULL DEFAULT TRUE,
    auto_execute_authorized_memory_writes BOOLEAN NOT NULL DEFAULT FALSE,
    confirm_medium_risk BOOLEAN NOT NULL DEFAULT TRUE,
    allow_auto_task_extraction BOOLEAN NOT NULL DEFAULT FALSE,
    allowed_scopes TEXT[] NOT NULL DEFAULT ARRAY['notes','tasks','reminders','journal','projects','calendar.internal','documents','reports','writing','memory'],
    require_approval_for_high_risk BOOLEAN NOT NULL DEFAULT TRUE CHECK (require_approval_for_high_risk = TRUE),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 9. Projects
CREATE TABLE IF NOT EXISTS public.projects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    objective TEXT NOT NULL DEFAULT '',
    details TEXT NOT NULL DEFAULT '',
    decisions_log TEXT NOT NULL DEFAULT '',
    follow_ups_log TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'on_hold', 'completed', 'archived')),
    deadline TIMESTAMPTZ,
    color_hex TEXT NOT NULL DEFAULT '#7C5CFF',
    version INTEGER NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. Notes
CREATE TABLE IF NOT EXISTS public.notes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    project_id UUID REFERENCES public.projects(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    body_markdown TEXT NOT NULL DEFAULT '',
    checklist JSONB NOT NULL DEFAULT '[]'::jsonb,
    category TEXT NOT NULL DEFAULT 'personal',
    folder_name TEXT NOT NULL DEFAULT 'General',
    tags TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    is_pinned BOOLEAN NOT NULL DEFAULT FALSE,
    ai_summary TEXT,
    history JSONB NOT NULL DEFAULT '[]'::jsonb,
    version INTEGER NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 6. JournalEntries
CREATE TABLE IF NOT EXISTS public.journal_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    entry_date DATE NOT NULL,
    main_goals TEXT NOT NULL DEFAULT '',
    today_priorities TEXT NOT NULL DEFAULT '',
    important_activities TEXT NOT NULL DEFAULT '',
    expected_achievements TEXT NOT NULL DEFAULT '',
    completed_activities TEXT NOT NULL DEFAULT '',
    unfinished_tasks TEXT NOT NULL DEFAULT '',
    challenges TEXT NOT NULL DEFAULT '',
    lessons_learned TEXT NOT NULL DEFAULT '',
    tomorrow_priorities TEXT NOT NULL DEFAULT '',
    mood_score SMALLINT CHECK (mood_score IS NULL OR mood_score BETWEEN 1 AND 5),
    gratitude_text TEXT NOT NULL DEFAULT '',
    ai_summary TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, entry_date)
);

-- 7. Tasks
CREATE TABLE IF NOT EXISTS public.tasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    project_id UUID REFERENCES public.projects(id) ON DELETE SET NULL,
    parent_task_id UUID REFERENCES public.tasks(id) ON DELETE SET NULL,
    source_note_id UUID REFERENCES public.notes(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    category TEXT NOT NULL DEFAULT 'General',
    priority TEXT NOT NULL DEFAULT 'medium' CHECK (priority IN ('urgent', 'high', 'medium', 'low')),
    status TEXT NOT NULL DEFAULT 'notStarted' CHECK (status IN ('notStarted', 'inProgress', 'completed', 'overdue', 'cancelled')),
    start_date TIMESTAMPTZ,
    due_date TIMESTAMPTZ,
    has_due_time BOOLEAN NOT NULL DEFAULT FALSE,
    estimated_minutes INTEGER,
    recurrence_rule JSONB,
    dependency_ids UUID[] NOT NULL DEFAULT ARRAY[]::UUID[],
    sort_order INTEGER NOT NULL DEFAULT 0,
    completed_at TIMESTAMPTZ,
    version INTEGER NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 8. Subtasks
CREATE TABLE IF NOT EXISTS public.subtasks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    task_id UUID NOT NULL REFERENCES public.tasks(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    is_completed BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 10. Reminders
CREATE TABLE IF NOT EXISTS public.reminders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    linked_task_id UUID REFERENCES public.tasks(id) ON DELETE SET NULL,
    linked_note_id UUID REFERENCES public.notes(id) ON DELETE SET NULL,
    linked_event_id TEXT,
    title TEXT NOT NULL,
    body TEXT NOT NULL DEFAULT '',
    fire_date TIMESTAMPTZ NOT NULL,
    offset_minutes INTEGER NOT NULL DEFAULT 0,
    is_completed BOOLEAN NOT NULL DEFAULT FALSE,
    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    recurrence_rule JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 11. CalendarReferences
CREATE TABLE IF NOT EXISTS public.calendar_references (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    linked_project_id UUID REFERENCES public.projects(id) ON DELETE SET NULL,
    linked_note_id UUID REFERENCES public.notes(id) ON DELETE SET NULL,
    external_event_identifier TEXT,
    source TEXT NOT NULL DEFAULT 'internalAgenda' CHECK (source IN ('internalAgenda', 'appleCalendar', 'googleCalendar')),
    title TEXT NOT NULL,
    notes TEXT NOT NULL DEFAULT '',
    location TEXT,
    start_date TIMESTAMPTZ NOT NULL,
    end_date TIMESTAMPTZ NOT NULL,
    is_all_day BOOLEAN NOT NULL DEFAULT FALSE,
    is_meeting BOOLEAN NOT NULL DEFAULT FALSE,
    recurrence_rule JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (end_date >= start_date)
);

-- 12. Conversations
CREATE TABLE IF NOT EXISTS public.conversations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    title TEXT NOT NULL DEFAULT 'New Conversation',
    active_language TEXT NOT NULL DEFAULT 'id',
    active_personality TEXT NOT NULL DEFAULT 'adaptive',
    is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 13. Messages
CREATE TABLE IF NOT EXISTS public.messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    role TEXT NOT NULL CHECK (role IN ('user', 'assistant', 'system')),
    content TEXT NOT NULL,
    agent_used TEXT,
    inference_target TEXT,
    citations_summary TEXT,
    action_id UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 14. MemoryFacts
CREATE TABLE IF NOT EXISTS public.memory_facts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    content TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'other',
    source_kind TEXT NOT NULL DEFAULT 'userStatement',
    confidence DOUBLE PRECISION NOT NULL DEFAULT 0.9 CHECK (confidence BETWEEN 0 AND 1),
    approval_status TEXT NOT NULL DEFAULT 'pending' CHECK (approval_status IN ('pending', 'approved', 'rejected')),
    sensitivity TEXT NOT NULL DEFAULT 'normal' CHECK (sensitivity IN ('low', 'normal', 'sensitive', 'highlySensitive')),
    expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 15. MemorySources
CREATE TABLE IF NOT EXISTS public.memory_sources (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    memory_fact_id UUID NOT NULL REFERENCES public.memory_facts(id) ON DELETE CASCADE,
    source_type TEXT NOT NULL,
    reference_id UUID,
    reference_title TEXT NOT NULL DEFAULT '',
    excerpt TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 16. Documents
CREATE TABLE IF NOT EXISTS public.documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    project_id UUID REFERENCES public.projects(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    file_name TEXT NOT NULL,
    file_extension TEXT NOT NULL,
    storage_key TEXT NOT NULL,
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    category TEXT NOT NULL DEFAULT 'documents',
    processing_status TEXT NOT NULL DEFAULT 'imported' CHECK (processing_status IN ('imported', 'extracting', 'indexed', 'failed', 'unsupported')),
    processing_error TEXT,
    extracted_text TEXT NOT NULL DEFAULT '',
    ai_summary TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 17. Attachments
CREATE TABLE IF NOT EXISTS public.attachments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    linked_note_id UUID REFERENCES public.notes(id) ON DELETE SET NULL,
    linked_task_id UUID REFERENCES public.tasks(id) ON DELETE SET NULL,
    linked_document_id UUID REFERENCES public.documents(id) ON DELETE SET NULL,
    file_name TEXT NOT NULL,
    mime_type TEXT NOT NULL DEFAULT 'application/octet-stream',
    storage_key TEXT NOT NULL,
    is_encrypted_at_rest BOOLEAN NOT NULL DEFAULT TRUE,
    file_size_bytes BIGINT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 18. KnowledgeChunks (pgvector RAG store)
CREATE TABLE IF NOT EXISTS public.knowledge_chunks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    source_id UUID NOT NULL,
    source_type TEXT NOT NULL CHECK (source_type IN ('note', 'document', 'journal', 'project', 'memory')),
    source_title TEXT NOT NULL,
    source_date TIMESTAMPTZ NOT NULL,
    category TEXT NOT NULL DEFAULT 'documents',
    chunk_index INTEGER NOT NULL DEFAULT 0,
    content_text TEXT NOT NULL,
    embedding extensions.vector(1536),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 19. AIActionLogs (Immutable audit trail — users may read/insert their own logs, never alter history)
CREATE TABLE IF NOT EXISTS public.ai_action_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    action_id UUID NOT NULL,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    tool_name TEXT NOT NULL,
    authorization_scope TEXT NOT NULL,
    risk_level TEXT NOT NULL CHECK (risk_level IN ('low', 'medium', 'high')),
    execution_status TEXT NOT NULL CHECK (execution_status IN ('proposed', 'awaitingApproval', 'approved', 'executing', 'succeeded', 'failed', 'rejected', 'cancelled')),
    parameters JSONB NOT NULL DEFAULT '{}'::jsonb,
    result_summary TEXT NOT NULL DEFAULT '',
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 20. Integrations
CREATE TABLE IF NOT EXISTS public.integrations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    provider TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'notConnected' CHECK (status IN ('connected', 'notConnected', 'permissionDenied', 'pendingConfiguration', 'syncError')),
    permissions_summary TEXT NOT NULL DEFAULT '',
    encrypted_token_ref TEXT,
    last_synced_at TIMESTAMPTZ,
    last_error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, provider)
);

-- 21. NotificationPreferences
CREATE TABLE IF NOT EXISTS public.notification_preferences (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
    morning_briefing_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    morning_briefing_hour SMALLINT NOT NULL DEFAULT 7,
    morning_briefing_minute SMALLINT NOT NULL DEFAULT 30,
    deadline_alerts_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    task_reminders_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    evening_review_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    evening_review_hour SMALLINT NOT NULL DEFAULT 20,
    evening_review_minute SMALLINT NOT NULL DEFAULT 30,
    weekly_summary_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    smart_suggestions_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- =============================================================================
-- Foreign Key & RLS Ownership Indexes (Supabase Best Practice: index every FK!)
-- =============================================================================
CREATE INDEX IF NOT EXISTS idx_projects_user_id ON public.projects (user_id);
CREATE INDEX IF NOT EXISTS idx_notes_user_updated ON public.notes (user_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_notes_project_id ON public.notes (project_id);
CREATE INDEX IF NOT EXISTS idx_journal_user_date ON public.journal_entries (user_id, entry_date DESC);
CREATE INDEX IF NOT EXISTS idx_tasks_user_due ON public.tasks (user_id, due_date);
CREATE INDEX IF NOT EXISTS idx_tasks_project_id ON public.tasks (project_id);
CREATE INDEX IF NOT EXISTS idx_tasks_parent_task_id ON public.tasks (parent_task_id);
CREATE INDEX IF NOT EXISTS idx_tasks_source_note_id ON public.tasks (source_note_id);
CREATE INDEX IF NOT EXISTS idx_subtasks_user_id ON public.subtasks (user_id);
CREATE INDEX IF NOT EXISTS idx_subtasks_task_id ON public.subtasks (task_id);
CREATE INDEX IF NOT EXISTS idx_reminders_user_fire ON public.reminders (user_id, fire_date);
CREATE INDEX IF NOT EXISTS idx_reminders_linked_task_id ON public.reminders (linked_task_id);
CREATE INDEX IF NOT EXISTS idx_reminders_linked_note_id ON public.reminders (linked_note_id);
CREATE INDEX IF NOT EXISTS idx_calendar_user_range ON public.calendar_references (user_id, start_date, end_date);
CREATE INDEX IF NOT EXISTS idx_calendar_linked_project_id ON public.calendar_references (linked_project_id);
CREATE INDEX IF NOT EXISTS idx_calendar_linked_note_id ON public.calendar_references (linked_note_id);
CREATE INDEX IF NOT EXISTS idx_conversations_user_updated ON public.conversations (user_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_messages_user_id ON public.messages (user_id);
CREATE INDEX IF NOT EXISTS idx_messages_conversation_id ON public.messages (conversation_id, created_at);
CREATE INDEX IF NOT EXISTS idx_memory_facts_user_status ON public.memory_facts (user_id, approval_status);
CREATE INDEX IF NOT EXISTS idx_memory_sources_user_id ON public.memory_sources (user_id);
CREATE INDEX IF NOT EXISTS idx_memory_sources_fact_id ON public.memory_sources (memory_fact_id);
CREATE INDEX IF NOT EXISTS idx_documents_user_id ON public.documents (user_id);
CREATE INDEX IF NOT EXISTS idx_documents_project_id ON public.documents (project_id);
CREATE INDEX IF NOT EXISTS idx_attachments_user_id ON public.attachments (user_id);
CREATE INDEX IF NOT EXISTS idx_attachments_linked_note_id ON public.attachments (linked_note_id);
CREATE INDEX IF NOT EXISTS idx_attachments_linked_task_id ON public.attachments (linked_task_id);
CREATE INDEX IF NOT EXISTS idx_attachments_linked_document_id ON public.attachments (linked_document_id);
CREATE INDEX IF NOT EXISTS idx_chunks_user_source ON public.knowledge_chunks (user_id, source_id);
CREATE INDEX IF NOT EXISTS idx_chunks_embedding_hnsw ON public.knowledge_chunks USING hnsw (embedding extensions.vector_cosine_ops);
CREATE INDEX IF NOT EXISTS idx_action_logs_user_created ON public.ai_action_logs (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_integrations_user_id ON public.integrations (user_id);

-- =============================================================================
-- Auto-Provision Default Records on Supabase Auth Sign-Up (Non-Exposed Schema)
-- =============================================================================
CREATE OR REPLACE FUNCTION private.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    INSERT INTO public.users (id, email, display_name)
    VALUES (NEW.id, NEW.email, COALESCE(NEW.raw_user_meta_data->>'display_name', ''))
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO public.user_profiles (user_id, full_name)
    VALUES (NEW.id, COALESCE(NEW.raw_user_meta_data->>'display_name', ''))
    ON CONFLICT (user_id) DO NOTHING;

    INSERT INTO public.user_preferences (user_id)
    VALUES (NEW.id)
    ON CONFLICT (user_id) DO NOTHING;

    INSERT INTO public.autonomy_rules (user_id)
    VALUES (NEW.id)
    ON CONFLICT (user_id) DO NOTHING;

    INSERT INTO public.notification_preferences (user_id)
    VALUES (NEW.id)
    ON CONFLICT (user_id) DO NOTHING;

    RETURN NEW;
END;
$$;

REVOKE EXECUTE ON FUNCTION private.handle_new_auth_user() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_created_daynote ON auth.users;
CREATE TRIGGER on_auth_user_created_daynote
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION private.handle_new_auth_user();

-- =============================================================================
-- Explicit Least-Privilege Grants & Per-Operation Supabase RLS Policies
-- =============================================================================

-- `public.users` (ownership column is `id`, not `user_id`)
REVOKE ALL ON TABLE public.users FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.users TO authenticated;

ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.users FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS users_select_own ON public.users;
CREATE POLICY users_select_own ON public.users
    FOR SELECT TO authenticated
    USING ((select auth.uid()) = id);

DROP POLICY IF EXISTS users_insert_own ON public.users;
CREATE POLICY users_insert_own ON public.users
    FOR INSERT TO authenticated
    WITH CHECK ((select auth.uid()) = id);

DROP POLICY IF EXISTS users_update_own ON public.users;
CREATE POLICY users_update_own ON public.users
    FOR UPDATE TO authenticated
    USING ((select auth.uid()) = id)
    WITH CHECK ((select auth.uid()) = id);

-- All standard `user_id`-scoped tables (full CRUD with cached `(select auth.uid())` & WITH CHECK)
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'user_profiles','user_preferences','autonomy_rules','projects','notes','journal_entries',
        'tasks','subtasks','reminders','calendar_references','conversations','messages',
        'memory_facts','memory_sources','documents','attachments','knowledge_chunks',
        'integrations','notification_preferences'
    ]
    LOOP
        EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC, anon;', tbl);
        EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.%I TO authenticated;', tbl);
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
        EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY;', tbl);

        EXECUTE format('DROP POLICY IF EXISTS %I_select_own ON public.%I;', tbl, tbl);
        EXECUTE format('CREATE POLICY %I_select_own ON public.%I FOR SELECT TO authenticated USING ((select auth.uid()) = user_id);', tbl, tbl);

        EXECUTE format('DROP POLICY IF EXISTS %I_insert_own ON public.%I;', tbl, tbl);
        EXECUTE format('CREATE POLICY %I_insert_own ON public.%I FOR INSERT TO authenticated WITH CHECK ((select auth.uid()) = user_id);', tbl, tbl);

        EXECUTE format('DROP POLICY IF EXISTS %I_update_own ON public.%I;', tbl, tbl);
        EXECUTE format('CREATE POLICY %I_update_own ON public.%I FOR UPDATE TO authenticated USING ((select auth.uid()) = user_id) WITH CHECK ((select auth.uid()) = user_id);', tbl, tbl);

        EXECUTE format('DROP POLICY IF EXISTS %I_delete_own ON public.%I;', tbl, tbl);
        EXECUTE format('CREATE POLICY %I_delete_own ON public.%I FOR DELETE TO authenticated USING ((select auth.uid()) = user_id);', tbl, tbl);
    END LOOP;
END $$;

-- `public.ai_action_logs`: append-only audit log (SELECT + INSERT only; no UPDATE/DELETE by user!)
REVOKE ALL ON TABLE public.ai_action_logs FROM PUBLIC, anon;
GRANT SELECT, INSERT ON TABLE public.ai_action_logs TO authenticated;

ALTER TABLE public.ai_action_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_action_logs FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS ai_action_logs_select_own ON public.ai_action_logs;
CREATE POLICY ai_action_logs_select_own ON public.ai_action_logs
    FOR SELECT TO authenticated
    USING ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS ai_action_logs_insert_own ON public.ai_action_logs;
CREATE POLICY ai_action_logs_insert_own ON public.ai_action_logs
    FOR INSERT TO authenticated
    WITH CHECK ((select auth.uid()) = user_id);
