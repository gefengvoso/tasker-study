-- ================================================================
-- Email Task Manager (STUDY COPY) — lookup / reference data
-- File 2 of 3  |  Run AFTER 01_schema.sql
--
-- The web app cannot render without these rows (status colours, priority
-- names, ...). They are configuration, not business data.
-- Idempotent: safe to run twice.
-- ================================================================

SET search_path = public;

-- ── Status (12 values; classification drives edit-locking in the UI) ──
INSERT INTO "Status" ("Name", "Color", "Description", "Ranking", "Classification") VALUES
  ('draft',        '#D9D9D9', 'טיוטה — ממתינה לאישור',      0,  'draft'),
  ('פתיחה',        '#C6EFCE', 'משימה חדשה שנפתחה',          1,  'open'),
  ('אפיון',        '#DDEBF7', 'בשלב אפיון',                 2,  'open'),
  ('פיתוח',        '#FFEB9C', 'בפיתוח פעיל',                3,  'open'),
  ('בדיקה',        '#FCE4D6', 'בשלב בדיקות',                4,  'open'),
  ('עליה לאוויר',  '#F4CCFF', 'עולה לייצור',                5,  'open'),
  ('ממתין ללקוח',  '#FFF2CC', 'ממתין לתגובת לקוח',          6,  'open'),
  ('ממתין לספק',   '#FFF2CC', 'ממתין לתגובת ספק',           7,  'open'),
  ('מושהה',        '#F2DCDB', 'מושהה זמנית',                8,  'open'),
  ('בוטל',         '#F2DCDB', 'בוטל',                       9,  'closed'),
  ('בוצע',         '#E2EFDA', 'הושלם בהצלחה',               10, 'closed'),
  ('nice-to-have', '#EDEDED', 'נחמד לצורך — אין עדיפות',    11, 'open')
ON CONFLICT ("Name") DO NOTHING;

-- ── Priority ─────────────────────────────────────────────────────
INSERT INTO "Priority" ("Name", "Description", "Color", "Ranking") VALUES
  ('critical', 'ייצור מושבת / לקוח חסום / אובדן נתונים', '#FF0000', 1),
  ('high',     'עדיפות גבוהה — דד-ליין תוך 48 שעות',      '#FFCCCC', 2),
  ('medium',   'פיתוח פעיל / לקוח ממתין',                 '#FFEB9C', 3),
  ('low',      'נחמד לצורך / באקלוג / ללא דד-ליין',       '#C6EFCE', 4)
ON CONFLICT ("Name") DO NOTHING;

-- ── Prompt: neutral placeholder ──────────────────────────────────
-- The study copy has no Claude API account connected, so nothing calls this
-- prompt. A row is kept so the Settings > "Prompt Version Management"
-- screen has something to display. Paste a real prompt there later if needed.
INSERT INTO "Prompt" ("Version", "Content", "is_active")
SELECT 'study-v0',
       'PLACEHOLDER (study copy): the email-classification prompt is not used because no Claude API / Outlook account is connected. Replace this text from Settings > Prompt Version Management if the live pipeline is ever enabled.',
       true
WHERE NOT EXISTS (SELECT 1 FROM "Prompt" WHERE "Version" = 'study-v0');

-- ── Ignored_Emails: one sample rule for the Settings screen ──────
INSERT INTO "Ignored_Emails" ("group_id", "field_name", "match_type", "value", "operator")
SELECT 1, 'sender', 'contains', 'noreply@', 'AND'
WHERE NOT EXISTS (
  SELECT 1 FROM "Ignored_Emails" WHERE "field_name" = 'sender' AND "value" = 'noreply@'
);
