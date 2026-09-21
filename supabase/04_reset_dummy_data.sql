-- ================================================================
-- Email Task Manager (STUDY COPY) — reset working data
-- OPTIONAL. Use it to wipe everything the app/dummy data created and
-- start over (then re-run 03_seed_dummy_data.sql).
--
-- Deletes:  Tasks, Subtasks, Updates, Email_Metadata, PromptLogs,
--           Task_Status_History, time_reports, Projects, Customers,
--           Involved_People (+ junction).
-- Keeps:    Status, Priority, Prompt, Ignored_Emails, SavedViews,
--           Report_Templates, holidays, day_status, API_Usage_Logs
--           and the table structure itself.
-- Serial counters restart at 1.
-- ================================================================

SET search_path = public;

TRUNCATE TABLE
  "Task_Status_History",
  "Updates",
  "PromptLogs",
  "time_reports",
  "Email_Metadata",
  "Subtasks",
  "Tasks",
  "Involved_People_Projects",
  "Involved_People",
  "Projects",
  "Customers"
RESTART IDENTITY CASCADE;
