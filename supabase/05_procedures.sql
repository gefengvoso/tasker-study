-- ================================================================
-- Tasker (STUDY COPY) — Stored Procedures and query functions
-- File 5  |  Run AFTER 01_schema.sql and 02_seed_lookups.sql
--
-- Implementation-stage requirement 2 ("DB + Stored Procedures").
-- The new API server (server/, Node + Express + pg) calls ONLY these
-- routines; it never writes to the tables directly.
--
-- PostgreSQL convention used here:
--   * writes  -> CREATE PROCEDURE sp_xxx(...)      called with  CALL sp_xxx(...)
--                results come back through INOUT parameters
--   * reads   -> CREATE FUNCTION sp_get_xxx(...) RETURNS TABLE
--                called with  SELECT * FROM sp_get_xxx(...)
--
-- Routines (grouped by the screen / API route that uses them):
--   Tasks CRUD ........ sp_create_task, sp_update_task, sp_delete_task,
--                       sp_get_tasks, sp_get_task_by_id
--   Status ............ sp_apply_status_update
--   Time reports ...... sp_add_time_report, sp_get_hours_summary
--   AI e-mail intake .. sp_ingest_email, sp_find_task_by_thread,
--                       sp_get_ai_context, sp_create_task_draft,
--                       sp_add_subtask, sp_add_update, sp_log_prompt,
--                       sp_log_api_usage
--   Human in the loop . sp_approve_draft, sp_reject_draft
--   Prompt management . sp_activate_prompt, sp_calc_extraction_accuracy
--   (login: sp_get_user_by_email lives in 06_app_users.sql)
--
-- Schema additions (additive only, no data is changed):
--   Email_Metadata."Message_ID"  — Gmail/Outlook message id, used to
--   reject duplicates when the same mail is posted twice.
--
-- Idempotent: safe to run twice (CREATE OR REPLACE / IF NOT EXISTS).
-- Errors are raised with RAISE EXCEPTION ... USING ERRCODE so the
-- server can map them to HTTP codes:
--   P0002 (no_data_found)       -> 404
--   22023 (invalid_parameter)   -> 400
-- ================================================================

SET search_path = public;

-- ── 0. Schema additions ─────────────────────────────────────────
ALTER TABLE "Email_Metadata" ADD COLUMN IF NOT EXISTS "Message_ID" text;
CREATE UNIQUE INDEX IF NOT EXISTS email_metadata_message_id_uq
  ON "Email_Metadata" ("Message_ID") WHERE "Message_ID" IS NOT NULL;
CREATE INDEX IF NOT EXISTS email_metadata_thread_idx ON "Email_Metadata" ("Thread_ID");
CREATE INDEX IF NOT EXISTS tasks_thread_idx          ON "Tasks" ("Mail_Thread_ID");


-- ================================================================
-- 1. HELPERS (internal)
-- ================================================================

-- Next free id in the running T-NNN series (T-001, T-002, ...).
-- Tasks and Subtasks share ONE series (see 01_schema.sql), so both
-- tables are checked. Both are locked briefly so two concurrent inserts
-- cannot get the same number (the lock is held until the transaction ends).
CREATE OR REPLACE FUNCTION fn_next_task_id()
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_max int;
BEGIN
  LOCK TABLE "Tasks", "Subtasks" IN SHARE ROW EXCLUSIVE MODE;
  SELECT COALESCE(MAX(n), 0) INTO v_max
    FROM (SELECT substring("ID" FROM '^T-(\d+)$')::int AS n FROM "Tasks"
          UNION ALL
          SELECT substring("Subtask_ID" FROM '^T-(\d+)$')::int FROM "Subtasks") ids;
  RETURN 'T-' || lpad((v_max + 1)::text, 3, '0');
END $$;

-- Status ids by classification (avoids hard-coding Hebrew names).
CREATE OR REPLACE FUNCTION fn_status_id(p_classification text)
RETURNS int LANGUAGE sql STABLE AS $$
  SELECT "ID" FROM "Status"
   WHERE "Classification" = p_classification
   ORDER BY "Ranking"
   LIMIT 1
$$;

-- Close the open Task_Status_History row and open a new one (Gantt).
CREATE OR REPLACE PROCEDURE sp_track_status_change(
  p_item_id   text,
  p_item_type text,          -- 'task' | 'subtask'
  p_status_id int
) LANGUAGE plpgsql AS $$
BEGIN
  UPDATE "Task_Status_History"
     SET "end_date" = CURRENT_DATE
   WHERE "task_id" = p_item_id AND "task_type" = p_item_type AND "end_date" IS NULL;

  INSERT INTO "Task_Status_History" ("task_id", "task_type", "status_id", "start_date", "end_date")
  VALUES (p_item_id, p_item_type, p_status_id, CURRENT_DATE, NULL);
END $$;

-- Shared field validation for task create / update.
CREATE OR REPLACE PROCEDURE sp_validate_task_fields(
  p_subject     text,
  p_project_id  int,
  p_status_id   int,
  p_priority_id int,
  p_start_date  date,
  p_due_date    date
) LANGUAGE plpgsql AS $$
BEGIN
  IF p_subject IS NULL OR btrim(p_subject) = '' THEN
    RAISE EXCEPTION 'subject is required' USING ERRCODE = '22023';
  END IF;
  IF length(p_subject) > 200 THEN
    RAISE EXCEPTION 'subject is longer than 200 characters' USING ERRCODE = '22023';
  END IF;
  IF p_project_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM "Projects" WHERE "ID" = p_project_id) THEN
    RAISE EXCEPTION 'project % does not exist', p_project_id USING ERRCODE = '22023';
  END IF;
  IF p_status_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM "Status" WHERE "ID" = p_status_id) THEN
    RAISE EXCEPTION 'status % does not exist', p_status_id USING ERRCODE = '22023';
  END IF;
  IF p_priority_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM "Priority" WHERE "ID" = p_priority_id) THEN
    RAISE EXCEPTION 'priority % does not exist', p_priority_id USING ERRCODE = '22023';
  END IF;
  IF p_start_date IS NOT NULL AND p_due_date IS NOT NULL AND p_due_date < p_start_date THEN
    RAISE EXCEPTION 'due date is before start date' USING ERRCODE = '22023';
  END IF;
END $$;


-- ================================================================
-- 2. TASKS CRUD  (REST: /api/tasks)
-- ================================================================

-- POST /api/tasks
CREATE OR REPLACE PROCEDURE sp_create_task(
  INOUT p_task_id       text,          -- pass NULL; returns the new id
  p_subject             text,
  p_description         text    DEFAULT NULL,
  p_project_id          int     DEFAULT NULL,
  p_status_id           int     DEFAULT NULL,   -- NULL = first 'open' status
  p_priority_id         int     DEFAULT NULL,
  p_owner               text    DEFAULT NULL,
  p_start_date          date    DEFAULT NULL,
  p_due_date            date    DEFAULT NULL,
  p_estimated_hours     numeric DEFAULT NULL,
  p_source              text    DEFAULT 'manual'
) LANGUAGE plpgsql AS $$
DECLARE
  v_status int := COALESCE(p_status_id, fn_status_id('open'));
  v_owner  text := p_owner;
BEGIN
  CALL sp_validate_task_fields(p_subject, p_project_id, v_status, p_priority_id, p_start_date, p_due_date);

  IF v_owner IS NULL OR v_owner = '' THEN
    SELECT "Owner" INTO v_owner FROM "Projects" WHERE "ID" = p_project_id;
  END IF;

  p_task_id := fn_next_task_id();

  INSERT INTO "Tasks" (
    "ID", "Task_ID", "Subject", "Description", "Status_ID", "Owner", "Project_ID",
    "Start_Date", "Due_Date", "Priority", "Source", "type", "estimated_hours",
    "Created_At", "Last_Updated")
  VALUES (
    p_task_id, p_task_id, btrim(p_subject), p_description, v_status, COALESCE(v_owner, ''), p_project_id,
    COALESCE(p_start_date, CURRENT_DATE), p_due_date, p_priority_id, COALESCE(p_source, 'manual'), 'NEW_TASK', p_estimated_hours,
    now(), now());

  CALL sp_track_status_change(p_task_id, 'task', v_status);
END $$;

-- PUT /api/tasks/:id   (full update of the editable fields)
CREATE OR REPLACE PROCEDURE sp_update_task(
  p_task_id         text,
  p_subject         text,
  p_description     text,
  p_project_id      int,
  p_status_id       int,
  p_priority_id     int,
  p_owner           text,
  p_start_date      date,
  p_due_date        date,
  p_estimated_hours numeric DEFAULT NULL,
  p_updated_by      text    DEFAULT ''
) LANGUAGE plpgsql AS $$
DECLARE
  v_old_status int;
BEGIN
  SELECT "Status_ID" INTO v_old_status FROM "Tasks" WHERE "ID" = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;

  CALL sp_validate_task_fields(p_subject, p_project_id, p_status_id, p_priority_id, p_start_date, p_due_date);

  UPDATE "Tasks" SET
    "Subject"         = btrim(p_subject),
    "Description"     = p_description,
    "Project_ID"      = p_project_id,
    "Priority"        = p_priority_id,
    "Owner"           = COALESCE(p_owner, ''),
    "Start_Date"      = p_start_date,
    "Due_Date"        = p_due_date,
    "estimated_hours" = p_estimated_hours,
    "Last_Updated"    = now()
  WHERE "ID" = p_task_id;

  -- A status change goes through the status procedure, so history,
  -- Completed_At and the Updates log stay consistent.
  IF p_status_id IS NOT NULL AND p_status_id IS DISTINCT FROM v_old_status THEN
    CALL sp_apply_status_update(p_task_id, p_status_id, NULL, p_updated_by);
  END IF;
END $$;

-- DELETE /api/tasks/:id   (Subtasks / Updates / time_reports cascade by FK)
CREATE OR REPLACE PROCEDURE sp_delete_task(
  p_task_id text
) LANGUAGE plpgsql AS $$
BEGIN
  DELETE FROM "Tasks" WHERE "ID" = p_task_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;
  -- Gantt history has no FK (it points at two tables), clean it explicitly.
  DELETE FROM "Task_Status_History" WHERE "task_type" = 'task' AND "task_id" = p_task_id;
END $$;


-- One row per task with everything the list / detail screens show.
-- security_invoker: the view runs with the caller's rights, so RLS on
-- the base tables still applies (and anon/authenticated are revoked below).
CREATE OR REPLACE VIEW v_tasks_full WITH (security_invoker = true) AS
SELECT
  t."ID"                    AS task_id,
  t."Subject"               AS subject,
  t."Description"           AS description,
  s."ID"                    AS status_id,
  s."Name"                  AS status_name,
  s."Color"                 AS status_color,
  s."Classification"        AS status_classification,
  pr."ID"                   AS priority_id,
  pr."Name"                 AS priority_name,
  p."ID"                    AS project_id,
  p."Code"                  AS project_code,
  p."Name"                  AS project_name,
  c."ID"                    AS customer_id,
  c."Name"                  AS customer_name,
  t."Owner"                 AS owner,
  t."Start_Date"            AS start_date,
  t."Due_Date"              AS due_date,
  (t."Due_Date" < CURRENT_DATE AND COALESCE(s."Classification", 'open') = 'open') AS is_overdue,
  t."estimated_hours"       AS estimated_hours,
  COALESCE((SELECT SUM(tr."duration_hours") FROM "time_reports" tr
             WHERE tr."task_id" = t."ID"
                OR tr."subtask_id" IN (SELECT st."Subtask_ID" FROM "Subtasks" st WHERE st."Task_ID" = t."ID")), 0)
                            AS reported_hours,
  (SELECT COUNT(*)::int FROM "Subtasks" st WHERE st."Task_ID" = t."ID") AS subtask_count,
  t."Source"                AS source,
  t."type"                  AS ai_type,
  t."confidence"            AS confidence,
  t."notes"                 AS notes,
  t."Mail_Thread_ID"        AS mail_thread_id,
  t."Last_Update"           AS last_update_text,
  t."Created_At"            AS created_at,
  t."Completed_At"          AS completed_at,
  t."Last_Updated"          AS last_updated
FROM "Tasks" t
LEFT JOIN "Status"    s  ON s."ID"  = t."Status_ID"
LEFT JOIN "Priority"  pr ON pr."ID" = t."Priority"
LEFT JOIN "Projects"  p  ON p."ID"  = t."Project_ID"
LEFT JOIN "Customers" c  ON c."ID"  = p."Customer_ID";

-- GET /api/tasks?customer=&project=&status=&priority=&owner=&q=
CREATE OR REPLACE FUNCTION sp_get_tasks(
  p_customer_id    int     DEFAULT NULL,
  p_project_id     int     DEFAULT NULL,
  p_status_id      int     DEFAULT NULL,
  p_priority_id    int     DEFAULT NULL,
  p_owner          text    DEFAULT NULL,
  p_search         text    DEFAULT NULL,
  p_include_drafts boolean DEFAULT false,
  p_include_closed boolean DEFAULT true
) RETURNS SETOF v_tasks_full LANGUAGE sql STABLE AS $$
  SELECT *
    FROM v_tasks_full v
   WHERE (p_customer_id IS NULL OR v.customer_id = p_customer_id)
     AND (p_project_id  IS NULL OR v.project_id  = p_project_id)
     AND (p_status_id   IS NULL OR v.status_id   = p_status_id)
     AND (p_priority_id IS NULL OR v.priority_id = p_priority_id)
     AND (p_owner       IS NULL OR v.owner ILIKE '%' || p_owner || '%')
     AND (p_search      IS NULL OR v.subject ILIKE '%' || p_search || '%'
                                OR v.task_id ILIKE '%' || p_search || '%')
     AND (p_include_drafts OR COALESCE(v.status_classification, 'open') <> 'draft')
     AND (p_include_closed OR COALESCE(v.status_classification, 'open') <> 'closed')
   ORDER BY v.last_updated DESC NULLS LAST
$$;

-- GET /api/tasks/:id   (empty result -> 404 in the server)
CREATE OR REPLACE FUNCTION sp_get_task_by_id(
  p_task_id text
) RETURNS SETOF v_tasks_full LANGUAGE sql STABLE AS $$
  SELECT * FROM v_tasks_full WHERE task_id = p_task_id
$$;

-- Drafts waiting for review (screen "טיוטות")
CREATE OR REPLACE FUNCTION sp_get_drafts()
RETURNS SETOF v_tasks_full LANGUAGE sql STABLE AS $$
  SELECT * FROM v_tasks_full
   WHERE status_classification = 'draft' OR notes = 'needs-review'
   ORDER BY created_at DESC
$$;


-- ================================================================
-- 3. STATUS  (REST: PATCH /api/tasks/:id/status, AI STATUS_UPDATE)
-- ================================================================
CREATE OR REPLACE PROCEDURE sp_apply_status_update(
  p_task_id    text,
  p_status_id  int,
  p_note       text DEFAULT NULL,
  p_updated_by text DEFAULT ''
) LANGUAGE plpgsql AS $$
DECLARE
  v_old_status int;
  v_old_name   text;
  v_new_name   text;
  v_new_class  text;
  v_desc       text;
BEGIN
  SELECT t."Status_ID", s."Name"
    INTO v_old_status, v_old_name
    FROM "Tasks" t LEFT JOIN "Status" s ON s."ID" = t."Status_ID"
   WHERE t."ID" = p_task_id
   FOR UPDATE OF t;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;

  SELECT "Name", "Classification" INTO v_new_name, v_new_class
    FROM "Status" WHERE "ID" = p_status_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'status % does not exist', p_status_id USING ERRCODE = '22023';
  END IF;

  v_desc := COALESCE(v_old_name, '-') || ' -> ' || v_new_name
            || CASE WHEN p_note IS NOT NULL AND p_note <> '' THEN ': ' || p_note ELSE '' END;

  UPDATE "Tasks" SET
    "Status_ID"    = p_status_id,
    "Completed_At" = CASE WHEN v_new_class = 'closed' THEN COALESCE("Completed_At", now()) ELSE NULL END,
    "Last_Update"  = v_desc,
    "Last_Updated" = now()
  WHERE "ID" = p_task_id;

  IF p_status_id IS DISTINCT FROM v_old_status THEN
    CALL sp_track_status_change(p_task_id, 'task', p_status_id);
  END IF;

  INSERT INTO "Updates" ("Task_ID", "type", "Description", "Updated_By", "Update_Time", "Updated_At")
  VALUES (p_task_id, 'status_change', v_desc, COALESCE(p_updated_by, ''), now(), now());
END $$;


-- ================================================================
-- 4. TIME REPORTS  (REST: POST /api/time-reports, GET /api/reports/hours)
-- ================================================================
CREATE OR REPLACE PROCEDURE sp_add_time_report(
  INOUT p_report_id  int,            -- pass NULL; returns the new id
  p_date             date,
  p_start_time       text,           -- 'HH:MM'
  p_end_time         text,           -- 'HH:MM'
  p_task_id          text DEFAULT NULL,
  p_subtask_id       text DEFAULT NULL,   -- Subtasks."Subtask_ID" (e.g. T-017)
  p_description      text DEFAULT NULL,
  p_end_date         date DEFAULT NULL    -- for reports that pass midnight
) LANGUAGE plpgsql AS $$
DECLARE
  v_task_id  text := p_task_id;
  v_project  text;
  v_duration numeric;
BEGIN
  IF p_date IS NULL THEN
    RAISE EXCEPTION 'date is required' USING ERRCODE = '22023';
  END IF;
  IF p_start_time IS NULL OR p_start_time !~ '^([01]\d|2[0-3]):[0-5]\d$' THEN
    RAISE EXCEPTION 'start time must be HH:MM' USING ERRCODE = '22023';
  END IF;
  IF p_end_time IS NULL OR p_end_time !~ '^([01]\d|2[0-3]):[0-5]\d$' THEN
    RAISE EXCEPTION 'end time must be HH:MM' USING ERRCODE = '22023';
  END IF;
  IF p_task_id IS NULL AND p_subtask_id IS NULL THEN
    RAISE EXCEPTION 'a task or a subtask is required' USING ERRCODE = '22023';
  END IF;

  IF p_subtask_id IS NOT NULL THEN
    SELECT "Task_ID" INTO v_task_id FROM "Subtasks" WHERE "Subtask_ID" = p_subtask_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'subtask % not found', p_subtask_id USING ERRCODE = '22023';
    END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM "Tasks" WHERE "ID" = p_task_id) THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = '22023';
  END IF;

  v_duration := calc_duration_hours(p_date, p_start_time, p_end_time, p_end_date);
  IF v_duration IS NULL OR v_duration < 0.25 OR v_duration > 24 THEN
    RAISE EXCEPTION 'duration must be between 0.25 and 24 hours (got %)', v_duration USING ERRCODE = '22023';
  END IF;

  SELECT p."Code" INTO v_project
    FROM "Tasks" t LEFT JOIN "Projects" p ON p."ID" = t."Project_ID"
   WHERE t."ID" = v_task_id;

  -- Same shape the existing UI writes: a subtask report keeps task_id NULL.
  INSERT INTO "time_reports" (
    "date", "start_time", "end_time", "end_date", "duration_hours", "mission_description",
    "subtask_id", "task_id", "mission_code", "project")
  VALUES (
    p_date, p_start_time, p_end_time, p_end_date, v_duration, p_description,
    p_subtask_id,
    CASE WHEN p_subtask_id IS NULL THEN p_task_id END,
    COALESCE(p_subtask_id, p_task_id),
    v_project)
  RETURNING "id" INTO p_report_id;
END $$;

-- Hours per project per month (output screen 2 + Power BI)
CREATE OR REPLACE FUNCTION sp_get_hours_summary(
  p_from       date DEFAULT NULL,
  p_to         date DEFAULT NULL,
  p_project_id int  DEFAULT NULL
) RETURNS TABLE (
  project_id     int,
  project_code   text,
  project_name   text,
  month          date,
  month_label    text,
  total_hours    numeric,
  report_count   int,
  task_count     int
) LANGUAGE sql STABLE AS $$
  WITH r AS (
    SELECT tr.*,
           COALESCE(tr."task_id", st."Task_ID") AS resolved_task_id
      FROM "time_reports" tr
      LEFT JOIN "Subtasks" st ON st."Subtask_ID" = tr."subtask_id"
     WHERE (p_from IS NULL OR tr."date" >= p_from)
       AND (p_to   IS NULL OR tr."date" <= p_to)
  )
  SELECT p."ID", COALESCE(p."Code", r."project"), p."Name",
         date_trunc('month', r."date")::date,
         to_char(r."date", 'YYYY-MM'),
         ROUND(SUM(COALESCE(r."duration_hours", 0)), 2),
         COUNT(*)::int,
         COUNT(DISTINCT r.resolved_task_id)::int
    FROM r
    LEFT JOIN "Tasks"    t ON t."ID" = r.resolved_task_id
    LEFT JOIN "Projects" p ON p."ID" = t."Project_ID"
   WHERE (p_project_id IS NULL OR p."ID" = p_project_id)
   GROUP BY p."ID", COALESCE(p."Code", r."project"), p."Name",
            date_trunc('month', r."date"), to_char(r."date", 'YYYY-MM')
   ORDER BY 4 DESC, 2
$$;


-- ================================================================
-- 5. AI E-MAIL INTAKE  (REST: POST /api/ingest/email)
-- Flow in the server:
--   1. CALL sp_ingest_email            -> stop if duplicate / ignored
--   2. SELECT sp_find_task_by_thread   -> known thread? pass it to the AI
--   3. SELECT sp_get_ai_context()      -> projects + open tasks for the prompt
--   4. Gemini classifies, then by type:
--        NEW_TASK      -> CALL sp_create_task_draft
--        SUBTASK       -> CALL sp_add_subtask
--        STATUS_UPDATE -> CALL sp_apply_status_update
--        COMMENT       -> CALL sp_add_update
--   5. CALL sp_log_prompt + sp_log_api_usage
-- ================================================================

-- True when the e-mail matches a rule group in Ignored_Emails.
-- Inside a group: all rules must match (AND), unless a rule is marked OR,
-- in which case any match is enough.
CREATE OR REPLACE FUNCTION fn_is_ignored_email(
  p_sender     text,
  p_recipients text,
  p_subject    text
) RETURNS boolean LANGUAGE sql STABLE AS $$
  WITH rules AS (
    SELECT ie.group_id, ie.operator,
           CASE ie.field_name WHEN 'sender' THEN p_sender
                              WHEN 'recipients' THEN p_recipients
                              ELSE p_subject END AS val,
           ie.match_type, lower(ie.value) AS pat
      FROM "Ignored_Emails" ie
  ), checked AS (
    SELECT group_id, operator,
           CASE match_type
             WHEN 'contains'    THEN lower(COALESCE(val, '')) LIKE '%' || pat || '%'
             WHEN 'starts_with' THEN lower(COALESCE(val, '')) LIKE pat || '%'
             WHEN 'ends_with'   THEN lower(COALESCE(val, '')) LIKE '%' || pat
             ELSE                    lower(COALESCE(val, '')) = pat
           END AS hit
      FROM rules
  )
  SELECT COALESCE(bool_or(group_hit), false)
    FROM (SELECT group_id,
                 CASE WHEN bool_or(operator = 'OR') THEN bool_or(hit) ELSE bool_and(hit) END AS group_hit
            FROM checked GROUP BY group_id) g
$$;

CREATE OR REPLACE PROCEDURE sp_ingest_email(
  INOUT p_metadata_id  int,        -- pass NULL; returns the Email_Metadata id
  INOUT p_is_duplicate boolean,    -- pass NULL; true = message already stored
  INOUT p_is_ignored   boolean,    -- pass NULL; true = matched an ignore rule
  p_message_id         text,
  p_thread_id          text,
  p_sender             text,
  p_recipients         text,
  p_subject            text,
  p_body               text,
  p_received_at        timestamptz DEFAULT now()
) LANGUAGE plpgsql AS $$
BEGIN
  IF p_message_id IS NULL OR p_message_id = '' THEN
    RAISE EXCEPTION 'message id is required' USING ERRCODE = '22023';
  END IF;
  IF p_sender IS NULL OR p_sender = '' THEN
    RAISE EXCEPTION 'sender is required' USING ERRCODE = '22023';
  END IF;

  SELECT "ID" INTO p_metadata_id FROM "Email_Metadata" WHERE "Message_ID" = p_message_id;
  IF FOUND THEN
    p_is_duplicate := true;
    p_is_ignored   := false;
    RETURN;
  END IF;

  p_is_duplicate := false;
  p_is_ignored   := fn_is_ignored_email(p_sender, p_recipients, p_subject);
  IF p_is_ignored THEN
    p_metadata_id := NULL;           -- ignored mails are not stored
    RETURN;
  END IF;

  INSERT INTO "Email_Metadata" (
    "Message_ID", "Thread_ID", "Sender", "Recipients", "Subject", "Body",
    "Created_Date", "approval_status")
  VALUES (
    p_message_id, p_thread_id, p_sender, COALESCE(p_recipients, ''),
    COALESCE(NULLIF(p_subject, ''), '(no subject)'), p_body,
    COALESCE(p_received_at, now()), 'pending')
  RETURNING "ID" INTO p_metadata_id;
END $$;

-- The task an e-mail thread already belongs to (most recent first).
CREATE OR REPLACE FUNCTION sp_find_task_by_thread(
  p_thread_id text
) RETURNS TABLE (task_id text, subject text, status_name text, project_code text)
LANGUAGE sql STABLE AS $$
  SELECT t."ID", t."Subject", s."Name", p."Code"
    FROM "Tasks" t
    LEFT JOIN "Status"   s ON s."ID" = t."Status_ID"
    LEFT JOIN "Projects" p ON p."ID" = t."Project_ID"
   WHERE p_thread_id IS NOT NULL
     AND (t."Mail_Thread_ID" = p_thread_id
          OR t."ID" IN (SELECT em."Task_ID" FROM "Email_Metadata" em WHERE em."Thread_ID" = p_thread_id))
   ORDER BY t."Last_Updated" DESC NULLS LAST
   LIMIT 1
$$;

-- Everything the classifier needs in one JSON document.
CREATE OR REPLACE FUNCTION sp_get_ai_context()
RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object(
    'prompt', (SELECT jsonb_build_object('version', "Version", 'content', "Content")
                 FROM "Prompt" WHERE "is_active" ORDER BY "Created_At" DESC LIMIT 1),
    'statuses',   (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', "ID", 'name', "Name", 'classification', "Classification") ORDER BY "Ranking"), '[]') FROM "Status"),
    'priorities', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', "ID", 'name', "Name") ORDER BY "Ranking"), '[]') FROM "Priority"),
    'projects',   (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                      'id', p."ID", 'code', p."Code", 'name', p."Name", 'customer', c."Name", 'owner', p."Owner")
                      ORDER BY p."Code"), '[]')
                     FROM "Projects" p LEFT JOIN "Customers" c ON c."ID" = p."Customer_ID"
                    WHERE p."Status" = 'active'),
    'open_tasks', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                      'id', v.task_id, 'subject', v.subject, 'project_code', v.project_code,
                      'status', v.status_name, 'thread_id', v.mail_thread_id)
                      ORDER BY v.last_updated DESC), '[]')
                     FROM v_tasks_full v
                    WHERE COALESCE(v.status_classification, 'open') <> 'closed')
  )
$$;

-- NEW_TASK from an e-mail. High confidence -> open task right away;
-- medium/low -> draft that waits in the "טיוטות" screen.
CREATE OR REPLACE PROCEDURE sp_create_task_draft(
  INOUT p_task_id   text,          -- pass NULL; returns the new id
  p_metadata_id     int,
  p_subject         text,
  p_description     text    DEFAULT NULL,
  p_project_id      int     DEFAULT NULL,
  p_priority_id     int     DEFAULT NULL,
  p_due_date        date    DEFAULT NULL,
  p_confidence      text    DEFAULT 'low',   -- high | medium | low
  p_thread_id       text    DEFAULT NULL,
  p_involved_people text    DEFAULT NULL,
  p_owner           text    DEFAULT NULL
) LANGUAGE plpgsql AS $$
DECLARE
  v_is_high boolean := (p_confidence = 'high');
  v_status  int     := CASE WHEN p_confidence = 'high' THEN fn_status_id('open') ELSE fn_status_id('draft') END;
  v_owner   text    := p_owner;
BEGIN
  IF p_confidence NOT IN ('high', 'medium', 'low') THEN
    RAISE EXCEPTION 'confidence must be high, medium or low' USING ERRCODE = '22023';
  END IF;
  CALL sp_validate_task_fields(p_subject, p_project_id, v_status, p_priority_id, NULL, p_due_date);

  IF v_owner IS NULL OR v_owner = '' THEN
    SELECT "Owner" INTO v_owner FROM "Projects" WHERE "ID" = p_project_id;
  END IF;

  p_task_id := fn_next_task_id();

  INSERT INTO "Tasks" (
    "ID", "Task_ID", "Subject", "Description", "Status_ID", "Owner", "Project_ID",
    "Start_Date", "Due_Date", "Priority", "Source", "type", "confidence", "notes",
    "Mail_Thread_ID", "Involved_People", "Created_At", "Last_Updated")
  VALUES (
    p_task_id, p_task_id, btrim(p_subject), p_description, v_status, COALESCE(v_owner, ''), p_project_id,
    CURRENT_DATE, p_due_date, p_priority_id, 'email', 'NEW_TASK', p_confidence,
    CASE WHEN v_is_high THEN NULL ELSE 'needs-review' END,
    p_thread_id, p_involved_people, now(), now());

  UPDATE "Email_Metadata"
     SET "Task_ID" = p_task_id,
         "approval_status" = CASE WHEN v_is_high THEN 'approved' ELSE 'pending' END
   WHERE "ID" = p_metadata_id;

  CALL sp_track_status_change(p_task_id, 'task', v_status);
END $$;

-- SUBTASK (from an e-mail or from the UI). Gets the next id in the shared T-NNN series.
CREATE OR REPLACE PROCEDURE sp_add_subtask(
  INOUT p_subtask_id text,         -- pass NULL; returns the new id (e.g. T-035)
  p_task_id          text,
  p_subject          text,
  p_description      text    DEFAULT NULL,
  p_status_id        int     DEFAULT NULL,
  p_priority_id      int     DEFAULT NULL,
  p_owner            text    DEFAULT NULL,
  p_due_date         date    DEFAULT NULL,
  p_source           text    DEFAULT 'manual',
  p_thread_id        text    DEFAULT NULL,
  p_estimated_hours  numeric DEFAULT 4
) LANGUAGE plpgsql AS $$
DECLARE
  v_task   "Tasks"%ROWTYPE;
  v_status int;
  v_new_id int;
BEGIN
  SELECT * INTO v_task FROM "Tasks" WHERE "ID" = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;
  IF p_subject IS NULL OR btrim(p_subject) = '' THEN
    RAISE EXCEPTION 'subject is required' USING ERRCODE = '22023';
  END IF;

  v_status := COALESCE(p_status_id, fn_status_id('open'));

  p_subtask_id := fn_next_task_id();

  INSERT INTO "Subtasks" (
    "Subtask_ID", "Task_ID", "Subject", "Description", "Status_ID", "Priority", "Owner",
    "Due_Date", "Start_Date", "Source", "Mail_Thread_ID", "estimated_hours", "Created_At", "Last_Updated")
  VALUES (
    p_subtask_id, p_task_id, btrim(p_subject), p_description, v_status,
    COALESCE(p_priority_id, v_task."Priority"),
    COALESCE(NULLIF(p_owner, ''), v_task."Owner", ''),
    p_due_date, CURRENT_DATE, COALESCE(p_source, 'manual'), p_thread_id, p_estimated_hours, now(), now())
  RETURNING "ID" INTO v_new_id;

  UPDATE "Tasks" SET "Last_Updated" = now() WHERE "ID" = p_task_id;
  CALL sp_track_status_change(v_new_id::text, 'subtask', v_status);
END $$;

-- COMMENT (from an e-mail or from the UI) on a task or a subtask.
CREATE OR REPLACE PROCEDURE sp_add_update(
  INOUT p_update_id int,           -- pass NULL; returns the Updates id
  p_task_id         text,
  p_subtask_id      int     DEFAULT NULL,   -- Subtasks."ID"
  p_description     text    DEFAULT NULL,
  p_type            text    DEFAULT 'comment',
  p_updated_by      text    DEFAULT ''
) LANGUAGE plpgsql AS $$
DECLARE
  v_task_id text := p_task_id;
BEGIN
  IF p_description IS NULL OR btrim(p_description) = '' THEN
    RAISE EXCEPTION 'update text is required' USING ERRCODE = '22023';
  END IF;
  IF p_subtask_id IS NOT NULL THEN
    SELECT "Task_ID" INTO v_task_id FROM "Subtasks" WHERE "ID" = p_subtask_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'subtask % not found', p_subtask_id USING ERRCODE = 'P0002';
    END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM "Tasks" WHERE "ID" = p_task_id) THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;

  -- Same shape as the UI: a subtask comment stores only Subtask_ID.
  INSERT INTO "Updates" ("Task_ID", "Subtask_ID", "type", "Description", "Updated_By", "Update_Time", "Updated_At")
  VALUES (CASE WHEN p_subtask_id IS NULL THEN v_task_id END, p_subtask_id,
          COALESCE(p_type, 'comment'), p_description, COALESCE(p_updated_by, ''), now(), now())
  RETURNING "ID" INTO p_update_id;

  IF p_subtask_id IS NOT NULL THEN
    UPDATE "Subtasks" SET "Last_Updated" = now() WHERE "ID" = p_subtask_id;
  END IF;
  UPDATE "Tasks" SET "Last_Updated" = now(), "Last_Update" = left(p_description, 500)
   WHERE "ID" = v_task_id;
END $$;

-- One PromptLogs row per AI parse (approval_status filled in later on review).
CREATE OR REPLACE PROCEDURE sp_log_prompt(
  INOUT p_log_id    int,           -- pass NULL; returns Log_ID
  p_metadata_id     int,
  p_task_id         text,
  p_subtask_id      int,
  p_classification  text,          -- NEW_TASK | SUBTASK | STATUS_UPDATE | COMMENT | IGNORE
  p_subject         text    DEFAULT NULL,
  p_description     text    DEFAULT NULL,
  p_due_date        date    DEFAULT NULL,
  p_priority        text    DEFAULT NULL,
  p_thread_id       text    DEFAULT NULL,
  p_prompt_version  text    DEFAULT NULL,
  p_ai_values       jsonb   DEFAULT NULL
) LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO "PromptLogs" (
    "Metadata_ID", "Task_ID", "Subtask_ID", "Classification", "Final_Classification",
    "Subject", "Description", "Due_Date", "Priority", "Mail_Thread_ID",
    "Parser_Prompt_Version", "Final_Values", "Created_At")
  VALUES (
    p_metadata_id, p_task_id, p_subtask_id, COALESCE(p_classification, ''), '',
    p_subject, p_description, p_due_date, p_priority, p_thread_id,
    COALESCE(p_prompt_version, (SELECT "Version" FROM "Prompt" WHERE "is_active" ORDER BY "Created_At" DESC LIMIT 1)),
    p_ai_values, now())
  RETURNING "Log_ID" INTO p_log_id;
END $$;

-- Token / cost tracking for every AI call (Gemini or Claude).
CREATE OR REPLACE PROCEDURE sp_log_api_usage(
  p_email_subject text,
  p_thread_id     text,
  p_input_tokens  int,
  p_output_tokens int,
  p_cost_usd      numeric DEFAULT 0,
  p_source_type   text    DEFAULT 'email',   -- email | report
  p_is_ignored    boolean DEFAULT false
) LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO "API_Usage_Logs" (
    "email_subject", "thread_id", "is_ignored", "input_tokens", "output_tokens",
    "total_tokens", "cost_usd", "source_type")
  VALUES (
    p_email_subject, p_thread_id, COALESCE(p_is_ignored, false),
    COALESCE(p_input_tokens, 0), COALESCE(p_output_tokens, 0),
    COALESCE(p_input_tokens, 0) + COALESCE(p_output_tokens, 0),
    COALESCE(p_cost_usd, 0), COALESCE(p_source_type, 'email'));
END $$;


-- ================================================================
-- 6. HUMAN IN THE LOOP  (REST: POST /api/tasks/:id/approve | /reject)
-- ================================================================

-- Approve a draft. p_final_values holds the reviewer's edits, any of:
--   {"subject","description","project_id","priority_id","owner","start_date","due_date","type"}
-- Extraction accuracy = share of the 5 key fields the reviewer did NOT change
-- (subject, description, project, priority, due date).
CREATE OR REPLACE PROCEDURE sp_approve_draft(
  p_task_id      text,
  p_final_values jsonb DEFAULT '{}'::jsonb,
  p_approved_by  text  DEFAULT '',
  INOUT p_accuracy numeric DEFAULT NULL   -- returns the computed accuracy (0..1)
) LANGUAGE plpgsql AS $$
DECLARE
  t       "Tasks"%ROWTYPE;
  f       jsonb := COALESCE(p_final_values, '{}'::jsonb);
  v_same  int := 0;
  v_log   int;
  v_meta  int;
  v_prio  text;
  v_open  int;
BEGIN
  SELECT * INTO t FROM "Tasks" WHERE "ID" = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;
  IF t."Status_ID" IS DISTINCT FROM fn_status_id('draft') AND t."notes" IS DISTINCT FROM 'needs-review' THEN
    RAISE EXCEPTION 'task % is not a draft', p_task_id USING ERRCODE = '22023';
  END IF;

  v_same := (CASE WHEN NOT f ? 'subject'     OR f->>'subject'     IS NOT DISTINCT FROM t."Subject"             THEN 1 ELSE 0 END)
          + (CASE WHEN NOT f ? 'description' OR f->>'description' IS NOT DISTINCT FROM t."Description"         THEN 1 ELSE 0 END)
          + (CASE WHEN NOT f ? 'project_id'  OR (f->>'project_id')::int  IS NOT DISTINCT FROM t."Project_ID"   THEN 1 ELSE 0 END)
          + (CASE WHEN NOT f ? 'priority_id' OR (f->>'priority_id')::int IS NOT DISTINCT FROM t."Priority"     THEN 1 ELSE 0 END)
          + (CASE WHEN NOT f ? 'due_date'    OR (f->>'due_date')::date   IS NOT DISTINCT FROM t."Due_Date"     THEN 1 ELSE 0 END);
  p_accuracy := ROUND(v_same / 5.0, 2);

  CALL sp_validate_task_fields(
    COALESCE(f->>'subject', t."Subject"),
    CASE WHEN f ? 'project_id'  THEN (f->>'project_id')::int  ELSE t."Project_ID" END,
    NULL,
    CASE WHEN f ? 'priority_id' THEN (f->>'priority_id')::int ELSE t."Priority"   END,
    CASE WHEN f ? 'start_date'  THEN (f->>'start_date')::date ELSE t."Start_Date" END,
    CASE WHEN f ? 'due_date'    THEN (f->>'due_date')::date   ELSE t."Due_Date"   END);

  UPDATE "Tasks" SET
    "Subject"     = COALESCE(f->>'subject', "Subject"),
    "Description" = CASE WHEN f ? 'description' THEN f->>'description'          ELSE "Description" END,
    "Project_ID"  = CASE WHEN f ? 'project_id'  THEN (f->>'project_id')::int    ELSE "Project_ID"  END,
    "Priority"    = CASE WHEN f ? 'priority_id' THEN (f->>'priority_id')::int   ELSE "Priority"    END,
    "Owner"       = COALESCE(f->>'owner', "Owner"),
    "Start_Date"  = CASE WHEN f ? 'start_date'  THEN (f->>'start_date')::date   ELSE "Start_Date"  END,
    "Due_Date"    = CASE WHEN f ? 'due_date'    THEN (f->>'due_date')::date     ELSE "Due_Date"    END,
    "type"        = COALESCE(f->>'type', "type"),
    "notes"       = NULL
  WHERE "ID" = p_task_id;

  v_open := fn_status_id('open');
  CALL sp_apply_status_update(p_task_id, v_open, 'approved draft', p_approved_by);

  UPDATE "Email_Metadata" SET "approval_status" = 'approved' WHERE "Task_ID" = p_task_id;

  -- Close the AI parse log written at intake, or create one if missing.
  SELECT "Log_ID" INTO v_log FROM "PromptLogs"
   WHERE "Task_ID" = p_task_id AND "approval_status" IS NULL
   ORDER BY "Created_At" DESC LIMIT 1;
  IF v_log IS NULL THEN
    SELECT "ID"   INTO v_meta FROM "Email_Metadata" WHERE "Task_ID" = p_task_id LIMIT 1;
    SELECT "Name" INTO v_prio FROM "Priority" WHERE "ID" = t."Priority";
    CALL sp_log_prompt(v_log, v_meta, p_task_id, NULL, COALESCE(t."type", 'NEW_TASK'),
                       t."Subject", t."Description", t."Due_Date", v_prio, t."Mail_Thread_ID");
  END IF;
  UPDATE "PromptLogs" SET
    "approval_status"          = 'approved',
    "Final_Classification"     = COALESCE(f->>'type', t."type", 'NEW_TASK'),
    "Final_Values"             = f,
    "Extraction_Accuracy"      = p_accuracy,
    "Optimization_Review_Date" = now()
  WHERE "Log_ID" = v_log;
END $$;

-- Reject a draft: log it as rejected (accuracy 0), mark the e-mail, delete the task.
CREATE OR REPLACE PROCEDURE sp_reject_draft(
  p_task_id     text,
  p_rejected_by text DEFAULT ''
) LANGUAGE plpgsql AS $$
DECLARE
  t      "Tasks"%ROWTYPE;
  v_log  int;
  v_meta int;
  v_prio text;
BEGIN
  SELECT * INTO t FROM "Tasks" WHERE "ID" = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'task % not found', p_task_id USING ERRCODE = 'P0002';
  END IF;
  IF t."Status_ID" IS DISTINCT FROM fn_status_id('draft') AND t."notes" IS DISTINCT FROM 'needs-review' THEN
    RAISE EXCEPTION 'task % is not a draft', p_task_id USING ERRCODE = '22023';
  END IF;

  SELECT "Log_ID" INTO v_log FROM "PromptLogs"
   WHERE "Task_ID" = p_task_id AND "approval_status" IS NULL
   ORDER BY "Created_At" DESC LIMIT 1;
  IF v_log IS NULL THEN
    SELECT "ID"   INTO v_meta FROM "Email_Metadata" WHERE "Task_ID" = p_task_id LIMIT 1;
    SELECT "Name" INTO v_prio FROM "Priority" WHERE "ID" = t."Priority";
    CALL sp_log_prompt(v_log, v_meta, p_task_id, NULL, COALESCE(t."type", 'NEW_TASK'),
                       t."Subject", t."Description", t."Due_Date", v_prio, t."Mail_Thread_ID");
  END IF;
  -- PromptLogs.Task_ID is ON DELETE SET NULL, so the log survives the delete.
  UPDATE "PromptLogs" SET
    "approval_status"          = 'rejected',
    "Final_Classification"     = 'REJECTED',
    "Extraction_Accuracy"      = 0,
    "Optimization_Review_Date" = now()
  WHERE "Log_ID" = v_log;

  UPDATE "Email_Metadata" SET "approval_status" = 'rejected' WHERE "Task_ID" = p_task_id;

  CALL sp_delete_task(p_task_id);
END $$;


-- ================================================================
-- 7. PROMPT MANAGEMENT
-- ================================================================

-- Make one prompt version the active one (exactly one active at a time).
CREATE OR REPLACE PROCEDURE sp_activate_prompt(
  p_prompt_id int
) LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM "Prompt" WHERE "ID" = p_prompt_id) THEN
    RAISE EXCEPTION 'prompt % not found', p_prompt_id USING ERRCODE = 'P0002';
  END IF;
  UPDATE "Prompt" SET "is_active" = ("ID" = p_prompt_id)
   WHERE "is_active" OR "ID" = p_prompt_id;
END $$;

-- AI extraction accuracy per prompt version (reviewed parses only).
CREATE OR REPLACE FUNCTION sp_calc_extraction_accuracy(
  p_from date DEFAULT NULL,
  p_to   date DEFAULT NULL
) RETURNS TABLE (
  prompt_version  text,
  reviewed_count  int,
  approved_count  int,
  rejected_count  int,
  avg_accuracy    numeric
) LANGUAGE sql STABLE AS $$
  SELECT COALESCE(pl."Parser_Prompt_Version", '(none)'),
         COUNT(*)::int,
         COUNT(*) FILTER (WHERE pl."approval_status" = 'approved')::int,
         COUNT(*) FILTER (WHERE pl."approval_status" = 'rejected')::int,
         ROUND(AVG(pl."Extraction_Accuracy"), 2)
    FROM "PromptLogs" pl
   WHERE pl."approval_status" IS NOT NULL
     AND (p_from IS NULL OR pl."Created_At" >= p_from)
     AND (p_to   IS NULL OR pl."Created_At" <  p_to + 1)
   GROUP BY 1
   ORDER BY 1
$$;


-- ================================================================
-- 8. PERMISSIONS
-- Only the API server (connecting as the database owner through
-- DATABASE_URL) may run these routines. The browser roles used by
-- supabase-js (anon / authenticated) get no access, so nothing here is
-- reachable through the public REST/RPC endpoint.
-- ================================================================
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig, p.prokind
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND (p.proname LIKE 'sp\_%' OR p.proname LIKE 'fn\_%')
  LOOP
    EXECUTE format('REVOKE ALL ON %s %s FROM PUBLIC, anon, authenticated',
                   CASE WHEN r.prokind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, r.sig);
    -- Pin the search_path so a caller cannot redirect table names
    -- (Supabase advisor 0011 function_search_path_mutable).
    EXECUTE format('ALTER %s %s SET search_path = public',
                   CASE WHEN r.prokind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, r.sig);
  END LOOP;
END $$;
REVOKE ALL ON v_tasks_full FROM PUBLIC, anon, authenticated;

-- ================================================================
-- DONE. Next: 06_app_users.sql
-- Quick check:
--   SELECT task_id, subject, status_name, project_code FROM sp_get_tasks() LIMIT 5;
--   SELECT * FROM sp_get_hours_summary();
-- ================================================================
