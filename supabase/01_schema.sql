-- ================================================================
-- Email Task Manager (STUDY COPY) — Supabase schema
-- File 1 of 3  |  Run order: 01_schema.sql -> 02_seed_lookups.sql -> 03_seed_dummy_data.sql
--
-- What this is:
--   A single, consolidated schema that reproduces the live app's database
--   as it exists today (verified against the production project's actual
--   structure, not only the old .sql files, which had drifted):
--     * 14 core tables from supabase_schema.sql v3.0
--     * + Tasks.Comment / Tasks.Is_Rigid / Tasks.estimated_hours
--     * + Subtasks.Comment / Subtasks.estimated_hours
--     * + Task_Status_History   (used by the Gantt view)
--     * + API_Usage_Logs, Report_Templates
--     * + holidays, day_status, time_reports, calc_duration_hours()
--   Row Level Security: enabled everywhere; policies allow the
--   `authenticated` role only (the app signs in with email + password).
--
-- HOW TO USE (new, empty Supabase project):
--   Supabase Dashboard -> SQL Editor -> New query -> paste -> Run.
--   The script is idempotent: safe to run twice.
--
-- NOTE: contains NO data and NO credentials.
-- ================================================================

SET search_path = public;

-- ── 1. STATUS ───────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Status" (
  "ID"             serial PRIMARY KEY,
  "Name"           text   NOT NULL UNIQUE,
  "Color"          text   NOT NULL,
  "Description"    text,
  "Ranking"        int    NOT NULL,
  "Classification" text   NOT NULL
    CHECK ("Classification" IN ('draft', 'open', 'closed'))
);

-- ── 2. PRIORITY ─────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Priority" (
  "ID"          serial PRIMARY KEY,
  "Name"        text   NOT NULL UNIQUE,
  "Description" text,
  "Color"       text   NOT NULL,
  "Ranking"     int    NOT NULL
);

-- ── 3. CUSTOMERS ────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Customers" (
  "ID"             serial      PRIMARY KEY,
  "Name"           text        NOT NULL UNIQUE,
  "Owner"          text        NOT NULL DEFAULT '',
  "Activity"       text        NOT NULL DEFAULT 'active',
  "Last_Updated"   timestamptz DEFAULT now(),
  "Task_ID_Prefix" text
);

-- ── 4. PROJECTS ─────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Projects" (
  "ID"                   serial PRIMARY KEY,
  "Code"                 text   NOT NULL UNIQUE,          -- e.g. 010-010
  "Name"                 text   NOT NULL,
  "Description"          text,
  "Status"               text   NOT NULL DEFAULT 'active',
  "ProjectStart_Date"    date,
  "ProjectEnd_Date"      date,
  "ProjectEnd_Date_Type" text   NOT NULL DEFAULT 'flexible'
    CHECK ("ProjectEnd_Date_Type" IN ('flexible', 'hard')),
  "Owner"                text   NOT NULL DEFAULT '',
  "Customer_ID"          int    REFERENCES "Customers"("ID") ON DELETE SET NULL
);

-- ── 5. INVOLVED_PEOPLE ──────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Involved_People" (
  "ID"             serial PRIMARY KEY,
  "Email"          text   NOT NULL UNIQUE,
  "Name"           text,
  "Classification" text   NOT NULL DEFAULT 'other'
    CHECK ("Classification" IN ('customer', 'supplier', 'internal', 'other'))
);

-- ── 6. TASKS ────────────────────────────────────────────────────
-- ID is text: current format T-001 (a future format such as CUST-PROJ-TASK-001 is possible).
-- Tasks and Subtasks share ONE running T-NNN number series.
CREATE TABLE IF NOT EXISTS "Tasks" (
  "ID"              text        PRIMARY KEY,
  "Task_ID"         text        UNIQUE,
  "Subject"         text        NOT NULL,
  "Description"     text,
  "Status_ID"       int         REFERENCES "Status"("ID"),
  "Owner"           text        NOT NULL DEFAULT '',
  "Project_ID"      int         REFERENCES "Projects"("ID") ON DELETE SET NULL,
  "Start_Date"      date,
  "Due_Date"        date,
  "Created_At"      timestamptz DEFAULT now(),
  "Completed_At"    timestamptz,
  "Last_Updated"    timestamptz DEFAULT now(),
  "Priority"        int         REFERENCES "Priority"("ID"),
  "Source"          text        NOT NULL DEFAULT 'email',   -- email | manual | manual_reclassify
  "Involved_People" text,                                   -- comma-separated emails
  "Mail_Thread_ID"  text,
  "Last_Update"     text,
  "confidence"      text        CHECK ("confidence" IN ('high', 'medium', 'low')),
  "notes"           text,                                   -- 'needs-review' = shown in Review Queue
  "type"            text        CHECK ("type" IN ('NEW_TASK', 'SUBTASK', 'STATUS_UPDATE', 'COMMENT')),
  "estimated_hours" numeric,
  "Comment"         text,
  "Is_Rigid"        boolean     DEFAULT false
);

-- ── 7. SUBTASKS ─────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Subtasks" (
  "ID"              serial      PRIMARY KEY,
  "Subtask_ID"      text        UNIQUE,
  "Subject"         text        NOT NULL,
  "Description"     text,
  "Status_ID"       int         REFERENCES "Status"("ID"),
  "Owner"           text        NOT NULL DEFAULT '',
  "Task_ID"         text        REFERENCES "Tasks"("ID") ON DELETE CASCADE,
  "Start_Date"      date,
  "Due_Date"        date,
  "Created_At"      timestamptz DEFAULT now(),
  "Completed_At"    timestamptz,
  "Last_Updated"    timestamptz DEFAULT now(),
  "Priority"        int         REFERENCES "Priority"("ID"),
  "Source"          text        NOT NULL DEFAULT 'email',
  "Involved_People" text,
  "Mail_Thread_ID"  text,
  "Last_Update_ID"  text,
  "estimated_hours" numeric,
  "Comment"         text
);

-- ── 8. EMAIL_METADATA ───────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Email_Metadata" (
  "ID"              serial      PRIMARY KEY,
  "Task_ID"         text        REFERENCES "Tasks"("ID") ON DELETE SET NULL,
  "Subject"         text        NOT NULL,
  "Sender"          text        NOT NULL,
  "Recipients"      text        NOT NULL DEFAULT '',
  "Created_Date"    timestamptz,
  "Body"            text,
  "Thread_ID"       text,
  "approval_status" text        DEFAULT 'pending'
    CHECK ("approval_status" IN ('approved', 'rejected', 'pending'))
);

-- ── 9. UPDATES ──────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Updates" (
  "ID"          serial      PRIMARY KEY,
  "Task_ID"     text        REFERENCES "Tasks"("ID")    ON DELETE CASCADE,
  "Subtask_ID"  int         REFERENCES "Subtasks"("ID") ON DELETE CASCADE,
  "Update_Time" timestamptz DEFAULT now(),
  "type"        text        NOT NULL DEFAULT 'comment'
    CHECK ("type" IN ('status_change', 'comment', 'STATUS_UPDATE', 'COMMENT')),
  "Description" text,
  "Updated_By"  text        NOT NULL DEFAULT '',
  "Updated_At"  timestamptz DEFAULT now(),
  CONSTRAINT chk_update_has_parent
    CHECK ("Task_ID" IS NOT NULL OR "Subtask_ID" IS NOT NULL)
);

-- ── 10. IGNORED_EMAILS ──────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Ignored_Emails" (
  "ID"         serial PRIMARY KEY,
  "group_id"   int    NOT NULL DEFAULT 1,
  "field_name" text   NOT NULL
    CHECK ("field_name" IN ('subject', 'sender', 'recipients')),
  "match_type" text   NOT NULL
    CHECK ("match_type" IN ('contains', 'starts_with', 'ends_with', 'exact')),
  "value"      text   NOT NULL,
  "operator"   text   NOT NULL DEFAULT 'AND'
    CHECK ("operator" IN ('AND', 'OR'))
);

-- ── 11. PROMPT ──────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "Prompt" (
  "ID"         serial      PRIMARY KEY,
  "Version"    text        NOT NULL,
  "Content"    text        NOT NULL,
  "is_active"  boolean     NOT NULL DEFAULT false,
  "Created_At" timestamptz DEFAULT now()
);

-- ── 12. PROMPTLOGS ──────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "PromptLogs" (
  "Log_ID"                   serial      PRIMARY KEY,
  "Metadata_ID"              int         REFERENCES "Email_Metadata"("ID") ON DELETE SET NULL,
  "Task_ID"                  text        REFERENCES "Tasks"("ID")          ON DELETE SET NULL,
  "Subtask_ID"               int         REFERENCES "Subtasks"("ID")       ON DELETE SET NULL,
  "Classification"           text        NOT NULL,
  "Final_Classification"     text        NOT NULL DEFAULT '',
  "Subject"                  text,
  "Description"              text,
  "Start_Date"               date,
  "Due_Date"                 date,
  "Created_At"               timestamptz DEFAULT now(),
  "Priority"                 text,
  "Involved_People"          text,
  "Mail_Thread_ID"           text,
  "Last_Update_ID"           text,
  "Parser_Prompt_Version"    text,
  "Optimization_Review_Date" timestamptz,
  "Extraction_Accuracy"      numeric(5,2),
  "approval_status"          text
    CHECK ("approval_status" IN ('approved', 'rejected')),
  "Prompt_Update_Version"    text,
  "Prompt_Update_Date"       timestamptz,
  "Final_Values"             jsonb
);

-- ── 13. SAVEDVIEWS ──────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS "SavedViews" (
  "id"           serial      PRIMARY KEY,
  "name"         text        NOT NULL,
  "owner_email"  text,
  "filter_json"  jsonb,
  "columns_json" jsonb,
  "sort_json"    jsonb,
  "is_default"   boolean     NOT NULL DEFAULT false,
  "created_at"   timestamptz DEFAULT now()
);

-- ── 14. INVOLVED_PEOPLE_PROJECTS (many-to-many junction) ────────
CREATE TABLE IF NOT EXISTS "Involved_People_Projects" (
  "person_id"  int NOT NULL REFERENCES "Involved_People"("ID") ON DELETE CASCADE,
  "project_id" int NOT NULL REFERENCES "Projects"("ID")        ON DELETE CASCADE,
  PRIMARY KEY ("person_id", "project_id")
);

-- ── 15. TASK_STATUS_HISTORY (Gantt view) ────────────────────────
-- task_id holds Tasks."ID" when task_type = 'task',
-- and Subtasks."ID" (the numeric serial, stored as text) when task_type = 'subtask'.
-- No FK by design: it points at two different tables.
CREATE TABLE IF NOT EXISTS "Task_Status_History" (
  "id"         bigserial PRIMARY KEY,
  "task_id"    text      NOT NULL,
  "task_type"  text      NOT NULL CHECK ("task_type" IN ('task', 'subtask')),
  "status_id"  int,
  "start_date" date,
  "end_date"   date
);
CREATE INDEX IF NOT EXISTS idx_tsh_task ON "Task_Status_History" ("task_type", "task_id");

-- ── 16. API_USAGE_LOGS (Claude API token / cost tracking) ───────
CREATE TABLE IF NOT EXISTS "API_Usage_Logs" (
  "id"                          serial        PRIMARY KEY,
  "created_at"                  timestamptz   DEFAULT now(),
  "email_subject"               text,
  "thread_id"                   text,
  "is_ignored"                  boolean       NOT NULL DEFAULT false,
  "input_tokens"                int           NOT NULL DEFAULT 0,
  "output_tokens"               int           NOT NULL DEFAULT 0,
  "cache_read_input_tokens"     int           NOT NULL DEFAULT 0,
  "cache_creation_input_tokens" int           NOT NULL DEFAULT 0,
  "total_tokens"                int           NOT NULL DEFAULT 0,
  "cost_usd"                    numeric(10,6) NOT NULL DEFAULT 0,
  "source_type"                 text          NOT NULL DEFAULT 'email'   -- email | report
);
CREATE INDEX IF NOT EXISTS idx_api_usage_logs_source_type ON "API_Usage_Logs" ("source_type");

-- ── 17. REPORT_TEMPLATES (executive-summary presets) ────────────
CREATE TABLE IF NOT EXISTS "Report_Templates" (
  "id"                  uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  "name"                text        NOT NULL,
  "created_at"          timestamptz NOT NULL DEFAULT now(),
  "created_by"          text,
  "project_filter"      text        NOT NULL DEFAULT 'all'
    CHECK ("project_filter" IN ('all', 'active', 'selected')),
  "selected_projects"   jsonb       NOT NULL DEFAULT '[]',
  "excluded_statuses"   jsonb       NOT NULL DEFAULT '[]',
  "days_since_update"   int,
  "include_subtasks"    boolean     NOT NULL DEFAULT true,
  "include_updates"     boolean     NOT NULL DEFAULT true,
  "owner_filter"        text,
  "overdue_only"        boolean     NOT NULL DEFAULT false,
  "priority_filter"     jsonb       NOT NULL DEFAULT '[]',
  "output_format"       text        NOT NULL DEFAULT 'table'
    CHECK ("output_format" IN ('table', 'text', 'ai')),
  "report_title"        text        NOT NULL DEFAULT 'תקציר מנהלים',
  "company_name"        text,
  "is_scheduled"        boolean     NOT NULL DEFAULT false,
  "schedule_frequency"  text
    CHECK ("schedule_frequency" IN ('daily', 'weekly', 'monthly') OR "schedule_frequency" IS NULL),
  "schedule_day"        int,
  "schedule_time"       time,
  "recipients"          jsonb       NOT NULL DEFAULT '[]',
  "email_subject"       text,
  "last_sent_at"        timestamptz
);

-- ── 18. WORK-HOURS TRACKING: holidays / day_status / time_reports ─
CREATE TABLE IF NOT EXISTS "holidays" (
  "id"          serial       PRIMARY KEY,
  "date"        date         NOT NULL UNIQUE,
  "name"        text         NOT NULL,
  "quota_hours" numeric(4,1) NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS "day_status" (
  "date"   date PRIMARY KEY,
  "status" text NOT NULL DEFAULT 'normal'
    CHECK ("status" IN ('normal', 'vacation', 'sick'))
);

CREATE TABLE IF NOT EXISTS "time_reports" (
  "id"                  serial        PRIMARY KEY,
  "date"                date          NOT NULL,
  "subtask_id"          text          REFERENCES "Subtasks"("Subtask_ID") ON DELETE CASCADE,
  "mission_code"        text,
  "project"             text,
  "start_time"          text          NOT NULL,
  "end_time"            text,
  "end_date"            date,
  "duration_hours"      numeric(6,2),
  "mission_description" text,
  "created_at"          timestamptz   DEFAULT now(),
  "task_id"             text          REFERENCES "Tasks"("ID") ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS time_reports_task_id_idx ON "time_reports" ("task_id");

CREATE OR REPLACE FUNCTION calc_duration_hours(
  p_date       date,
  p_start_time text,
  p_end_time   text,
  p_end_date   date
) RETURNS numeric AS $$
DECLARE
  start_ts timestamptz;
  end_ts   timestamptz;
BEGIN
  IF p_start_time IS NULL OR p_end_time IS NULL THEN
    RETURN NULL;
  END IF;
  start_ts := (p_date::text || ' ' || p_start_time)::timestamptz;
  end_ts   := (COALESCE(p_end_date, p_date)::text || ' ' || p_end_time)::timestamptz;
  RETURN ROUND(EXTRACT(EPOCH FROM (end_ts - start_ts)) / 3600.0, 2);
END;
$$ LANGUAGE plpgsql STABLE;


-- ================================================================
-- ROW LEVEL SECURITY
-- The app signs in with Supabase Auth (email + password), so every
-- table is open to the `authenticated` role only. The `anon` role
-- (the publishable key without a login) can read/write nothing.
-- ================================================================
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'Status','Priority','Customers','Projects','Involved_People',
    'Tasks','Subtasks','Email_Metadata','Updates','Ignored_Emails',
    'Prompt','PromptLogs','SavedViews','Involved_People_Projects',
    'Task_Status_History','API_Usage_Logs','Report_Templates',
    'holidays','day_status','time_reports'
  ] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('DROP POLICY IF EXISTS allow_authenticated ON public.%I', t);
    EXECUTE format(
      'CREATE POLICY allow_authenticated ON public.%I FOR ALL TO authenticated USING (true) WITH CHECK (true)', t);
  END LOOP;
END $$;

-- ================================================================
-- DONE. Next: 02_seed_lookups.sql
-- Also create a login user: Dashboard -> Authentication -> Users -> Add user
-- (tick "Auto Confirm User"). See ../README-STUDY.md.
-- ================================================================
