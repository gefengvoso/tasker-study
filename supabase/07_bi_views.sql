-- ================================================================
-- Tasker (STUDY COPY) — reporting views for Power BI
-- File 7  |  Run AFTER 05_procedures.sql
--
-- Implementation-stage requirement 7 ("Power BI report").
-- Power BI Desktop -> Get Data -> PostgreSQL database
--   (Supabase: Project Settings -> Database -> connection string, port 5432/6543)
-- and load the four v_bi_* views below. They are flat, one row per fact,
-- with readable names, so no modelling is needed in Power BI.
--
-- security_invoker = true: each view runs with the rights of whoever
-- queries it, so RLS still applies, and the browser roles are revoked.
-- Idempotent: safe to run twice.
-- ================================================================

SET search_path = public;

-- ── Tasks: status, priority, overdue, hours ─────────────────────
CREATE OR REPLACE VIEW v_bi_tasks WITH (security_invoker = true) AS
SELECT
  v.task_id,
  v.subject,
  v.customer_name,
  v.project_code,
  v.project_name,
  v.project_code || ' ' || v.project_name     AS project_label,
  v.status_name,
  v.status_classification,
  v.priority_name,
  COALESCE(pr."Ranking", 99)                  AS priority_rank,
  v.owner,
  v.source,
  v.confidence,
  v.start_date,
  v.due_date,
  v.created_at::date                          AS created_date,
  v.completed_at::date                        AS completed_date,
  v.is_overdue,
  CASE WHEN v.is_overdue THEN CURRENT_DATE - v.due_date END AS days_overdue,
  v.estimated_hours,
  v.reported_hours,
  v.subtask_count
FROM v_tasks_full v
LEFT JOIN "Priority" pr ON pr."ID" = v.priority_id
WHERE COALESCE(v.status_classification, 'open') <> 'draft';

-- ── Hours: one row per time report, resolved to task + project ──
CREATE OR REPLACE VIEW v_bi_hours WITH (security_invoker = true) AS
SELECT
  tr."id"                                     AS report_id,
  tr."date"                                   AS report_date,
  date_trunc('month', tr."date")::date        AS report_month,
  to_char(tr."date", 'YYYY-MM')               AS month_label,
  COALESCE(tr."task_id", st."Task_ID")        AS task_id,
  tr."subtask_id",
  t."Subject"                                 AS task_subject,
  st."Subject"                                AS subtask_subject,
  COALESCE(p."Code", tr."project")            AS project_code,
  p."Name"                                    AS project_name,
  c."Name"                                    AS customer_name,
  tr."duration_hours",
  tr."mission_description"
FROM "time_reports" tr
LEFT JOIN "Subtasks"  st ON st."Subtask_ID" = tr."subtask_id"
LEFT JOIN "Tasks"     t  ON t."ID" = COALESCE(tr."task_id", st."Task_ID")
LEFT JOIN "Projects"  p  ON p."ID" = t."Project_ID"
LEFT JOIN "Customers" c  ON c."ID" = p."Customer_ID";

-- ── AI quality: one row per reviewed parse ──────────────────────
CREATE OR REPLACE VIEW v_bi_ai_accuracy WITH (security_invoker = true) AS
SELECT
  pl."Log_ID"                                 AS log_id,
  pl."Created_At"::date                       AS parsed_date,
  date_trunc('month', pl."Created_At")::date  AS parsed_month,
  pl."Parser_Prompt_Version"                  AS prompt_version,
  pl."Classification"                         AS ai_classification,
  pl."Final_Classification"                   AS final_classification,
  (pl."Classification" = pl."Final_Classification") AS classification_kept,
  pl."approval_status",
  pl."Extraction_Accuracy"                    AS extraction_accuracy
FROM "PromptLogs" pl
WHERE pl."approval_status" IS NOT NULL;

-- ── AI usage: tokens and cost per day ───────────────────────────
CREATE OR REPLACE VIEW v_bi_ai_usage WITH (security_invoker = true) AS
SELECT
  created_at::date                            AS usage_date,
  source_type,
  COUNT(*)                                    AS calls,
  SUM(input_tokens)                           AS input_tokens,
  SUM(output_tokens)                          AS output_tokens,
  SUM(total_tokens)                           AS total_tokens,
  ROUND(SUM(cost_usd), 4)                     AS cost_usd,
  COUNT(*) FILTER (WHERE is_ignored)          AS ignored_calls
FROM "API_Usage_Logs"
GROUP BY created_at::date, source_type;

REVOKE ALL ON v_bi_tasks, v_bi_hours, v_bi_ai_accuracy, v_bi_ai_usage FROM PUBLIC, anon, authenticated;

-- ================================================================
-- Optional: a read-only login just for Power BI (recommended instead of
-- giving Power BI the main database password). Run once, with your own password.
-- RLS stays on: the role gets a SELECT-only policy on the tables the views read.
--
--   CREATE ROLE powerbi_reader LOGIN PASSWORD '<password>';
--   GRANT USAGE ON SCHEMA public TO powerbi_reader;
--   GRANT SELECT ON v_bi_tasks, v_bi_hours, v_bi_ai_accuracy, v_bi_ai_usage, v_tasks_full TO powerbi_reader;
--   DO $$ DECLARE t text; BEGIN
--     FOREACH t IN ARRAY ARRAY['Tasks','Subtasks','Status','Priority','Projects','Customers',
--                              'time_reports','PromptLogs','API_Usage_Logs'] LOOP
--       EXECUTE format('GRANT SELECT ON public.%I TO powerbi_reader', t);
--       EXECUTE format('DROP POLICY IF EXISTS powerbi_read ON public.%I', t);
--       EXECUTE format('CREATE POLICY powerbi_read ON public.%I FOR SELECT TO powerbi_reader USING (true)', t);
--     END LOOP; END $$;
-- ================================================================
