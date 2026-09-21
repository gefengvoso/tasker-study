-- ================================================================
-- Email Task Manager (STUDY COPY) — dummy / demo data
-- File 3 of 3  |  Run AFTER 01_schema.sql and 02_seed_lookups.sql
--
-- 100% FICTIONAL. No real people, e-mail addresses, customers or
-- business data. All addresses use reserved *.example domains.
--
-- Content:
--   2 customers, 4 projects, 4 tasks per project (16 tasks), 18 subtasks,
--   23 updates (task level + subtask level), 12 e-mails,
--   status history for the Gantt view, 9 involved people.
--
--   Per project, one task of each kind:
--     - subtasks + updates   (T-001, T-005, T-009, T-013)
--     - subtasks only        (T-002, T-008, T-012, T-016)
--     - updates only         (T-003, T-006, T-011, T-015)
--     - neither              (T-004, T-007, T-010, T-014)
--   T-004 and T-014 are drafts (status 'draft', notes 'needs-review',
--   e-mail approval 'pending') so the Review Queue screen has content.
--
-- Dates are anchored around 2026-09-21 (a few tasks are overdue on purpose).
-- To load again from scratch run 04_reset_dummy_data.sql first.
-- ================================================================

SET search_path = public;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "Tasks") OR EXISTS (SELECT 1 FROM "Projects") THEN
    RAISE EXCEPTION 'Tasks/Projects are not empty. Run 04_reset_dummy_data.sql first (or keep your data and skip this file).';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM "Status") THEN
    RAISE EXCEPTION 'Status table is empty. Run 02_seed_lookups.sql first.';
  END IF;
END $$;

-- ── Customers ─────────────────────────────────────────────────
INSERT INTO "Customers" ("Name", "Owner", "Activity", "Task_ID_Prefix") VALUES
  ('Northwind Demo Ltd', 'maya.cohen@studydemo.example', 'active', 'NWD'),
  ('Bluebird Demo Co', 'omer.dan@studydemo.example', 'active', 'BBD');

-- ── Projects ──────────────────────────────────────────────────
INSERT INTO "Projects" ("Code","Name","Description","Status","ProjectStart_Date","ProjectEnd_Date","ProjectEnd_Date_Type","Owner","Customer_ID") VALUES
  ('010-010', 'סנכרון מלאי בין ERP לחנות מקוונת', 'אינטגרציה דו-כיוונית בין מערכת ה-ERP של הלקוח לחנות המקוונת שלו: מלאי, מחירים וסטטוס פריטים.', 'active', '2026-06-01', '2026-11-15', 'flexible', 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Customers" WHERE "Name" = 'Northwind Demo Ltd')),
  ('010-020', 'מחסן נתונים למכירות (DWH)', 'בניית מחסן נתונים ולוחות מחוונים לניתוח מכירות, כולל צינורות טעינה יומיים.', 'active', '2026-07-01', '2026-12-31', 'hard', 'noa.bar@studydemo.example', (SELECT "ID" FROM "Customers" WHERE "Name" = 'Northwind Demo Ltd')),
  ('020-010', 'פורטל קריאות שירות ללקוחות', 'פורטל לפתיחה ומעקב אחר קריאות שירות, עם התראות מייל על שינוי סטטוס.', 'active', '2026-05-15', '2026-10-30', 'hard', 'omer.dan@studydemo.example', (SELECT "ID" FROM "Customers" WHERE "Name" = 'Bluebird Demo Co')),
  ('020-020', 'אוטומציית אימות חשבוניות', 'אימות אוטומטי של חשבוניות ספקים לפני רישום במערכת הכספים והפניית חריגות לטיפול ידני.', 'active', '2026-08-01', '2026-12-15', 'flexible', 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Customers" WHERE "Name" = 'Bluebird Demo Co'));

-- ── Involved people ───────────────────────────────────────────
INSERT INTO "Involved_People" ("Email","Name","Classification") VALUES
  ('maya.cohen@studydemo.example', 'מאיה כהן', 'internal'),
  ('omer.dan@studydemo.example', 'עומר דן', 'internal'),
  ('noa.bar@studydemo.example', 'נועה בר', 'internal'),
  ('ron.avital@northwind-demo.example', 'רון אביטל', 'customer'),
  ('tal.sharon@northwind-demo.example', 'טל שרון', 'customer'),
  ('lior.golan@bluebird-demo.example', 'ליאור גולן', 'customer'),
  ('yael.mor@bluebird-demo.example', 'יעל מור', 'customer'),
  ('support@erp-vendor-demo.example', 'תמיכת ספק ERP (דמו)', 'supplier'),
  ('ops@cloud-host-demo.example', 'צוות אחסון ענן (דמו)', 'supplier');

-- ── Involved people <-> projects ──────────────────────────────
INSERT INTO "Involved_People_Projects" ("person_id","project_id")
SELECT p."ID", pr."ID" FROM (VALUES
  ('maya.cohen@studydemo.example', '010-010'),
  ('omer.dan@studydemo.example', '010-010'),
  ('ron.avital@northwind-demo.example', '010-010'),
  ('tal.sharon@northwind-demo.example', '010-010'),
  ('support@erp-vendor-demo.example', '010-010'),
  ('noa.bar@studydemo.example', '010-020'),
  ('omer.dan@studydemo.example', '010-020'),
  ('ron.avital@northwind-demo.example', '010-020'),
  ('tal.sharon@northwind-demo.example', '010-020'),
  ('omer.dan@studydemo.example', '020-010'),
  ('maya.cohen@studydemo.example', '020-010'),
  ('lior.golan@bluebird-demo.example', '020-010'),
  ('yael.mor@bluebird-demo.example', '020-010'),
  ('ops@cloud-host-demo.example', '020-010'),
  ('maya.cohen@studydemo.example', '020-020'),
  ('noa.bar@studydemo.example', '020-020'),
  ('omer.dan@studydemo.example', '020-020'),
  ('lior.golan@bluebird-demo.example', '020-020'),
  ('yael.mor@bluebird-demo.example', '020-020')
) AS v(email, code)
JOIN "Involved_People" p ON p."Email" = v.email
JOIN "Projects" pr ON pr."Code" = v.code;

-- ── Tasks ─────────────────────────────────────────────────────
INSERT INTO "Tasks" ("ID","Task_ID","Subject","Description","Status_ID","Owner","Project_ID","Start_Date","Due_Date","Created_At","Completed_At","Last_Updated","Priority","Source","Involved_People","Mail_Thread_ID","Last_Update","confidence","notes","type","estimated_hours","Comment","Is_Rigid") VALUES
  ('T-001', 'T-001', 'להגדיר מיפוי שדות בין מערכת ה-ERP לחנות המקוונת', 'מיפוי מק״ט, מחיר, כמות במלאי וסטטוס פריט בין שתי המערכות, כולל כללי המרה ותיעוד חריגים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-010'), '2026-08-03', '2026-09-30', '2026-08-03 09:00:00+03', NULL, '2026-09-14 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'maya.cohen@studydemo.example, omer.dan@studydemo.example, ron.avital@northwind-demo.example', 'STUDY-THR-001', 'כלל העיגול הוגדר. נשאר להגדיר התנהגות למחירי מבצע.', 'high', NULL, 'NEW_TASK', 40, 'המיפוי הסופי ממתין לאישור הלקוח על שדה המחיר.', false),
  ('T-002', 'T-002', 'להקים תהליך סנכרון מלאי לילי', 'תהליך אוטומטי שרץ בכל לילה ומעדכן את כמויות המלאי בחנות לפי נתוני ה-ERP.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בדיקה'), 'omer.dan@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-010'), '2026-08-17', '2026-09-25', '2026-08-17 09:00:00+03', NULL, '2026-09-01 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'manual', 'omer.dan@studydemo.example, ron.avital@northwind-demo.example', NULL, NULL, NULL, NULL, NULL, 24, NULL, false),
  ('T-003', 'T-003', 'לטפל בחריגות מלאי שלילי', 'זוהו מוצרים עם כמות שלילית לאחר הסנכרון. יש לברר עם הלקוח את מקור הפער ולהגדיר טיפול.', (SELECT "ID" FROM "Status" WHERE "Name" = 'ממתין ללקוח'), 'omer.dan@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-010'), '2026-09-01', '2026-09-15', '2026-09-01 09:00:00+03', NULL, '2026-09-08 16:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'omer.dan@studydemo.example, tal.sharon@northwind-demo.example', 'STUDY-THR-002', 'העברנו ללקוח רשימת מוצרים ונמתין לבירור מול המחסן שלהם.', 'high', NULL, 'NEW_TASK', 8, NULL, false),
  ('T-004', 'T-004', 'להכין מדריך למשתמשי ניהול המלאי', 'מדריך קצר למשתמשי הלקוח: איך לקרוא את דוח הסנכרון הלילי ומה עושים כשיש התראת כשל.', (SELECT "ID" FROM "Status" WHERE "Name" = 'draft'), 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-010'), NULL, NULL, '2026-09-18 09:00:00+03', NULL, '2026-09-18 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'low'), 'email', 'maya.cohen@studydemo.example, ron.avital@northwind-demo.example', 'STUDY-THR-003', NULL, 'medium', 'needs-review', 'NEW_TASK', NULL, NULL, false),
  ('T-005', 'T-005', 'לבנות צינור נתונים יומי ממערכת המכירות ל-DWH', 'טעינה יומית של הזמנות, שורות הזמנה ולקוחות אל שכבת הביניים של מחסן הנתונים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'noa.bar@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-020'), '2026-08-10', '2026-10-15', '2026-08-10 09:00:00+03', NULL, '2026-09-15 14:20:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'noa.bar@studydemo.example, omer.dan@studydemo.example, ron.avital@northwind-demo.example', 'STUDY-THR-004', 'הטעינה המצטברת עובדת על הזמנות. נשארו החזרות וביטולים.', 'high', NULL, 'NEW_TASK', 60, 'תאריך היעד קשיח - קשור למועד הצגה להנהלת הלקוח.', true),
  ('T-006', 'T-006', 'לאמת נתוני מכירות מול דוחות ההנהלה', 'השוואת סכומי מכירות חודשיים במחסן הנתונים מול הדוחות הקיימים של הלקוח וטיפול בפערים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בדיקה'), 'noa.bar@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-020'), '2026-09-07', '2026-10-02', '2026-09-07 09:00:00+03', NULL, '2026-09-16 09:30:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'noa.bar@studydemo.example, tal.sharon@northwind-demo.example', 'STUDY-THR-005', 'לאחר התאמת ההגדרה עברנו לשלב בדיקות מול הדוחות.', 'high', NULL, 'NEW_TASK', 16, NULL, false),
  ('T-007', 'T-007', 'להגדיר הרשאות גישה ללוחות המחוונים', 'הגדרת קבוצות משתמשים ורמות גישה ללוחות המחוונים לפי תפקיד.', (SELECT "ID" FROM "Status" WHERE "Name" = 'אפיון'), 'noa.bar@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-020'), '2026-09-14', '2026-11-05', '2026-09-14 09:00:00+03', NULL, '2026-09-14 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'low'), 'manual', 'noa.bar@studydemo.example, ron.avital@northwind-demo.example', NULL, NULL, NULL, NULL, NULL, NULL, NULL, false),
  ('T-008', 'T-008', 'לתכנן מודל כוכב לנתוני מכירות', 'תכנון טבלאות עובדות ומימדים (מוצר, לקוח, זמן) והגדרת מפתחות וקשרים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'noa.bar@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '010-020'), '2026-07-13', '2026-08-14', '2026-07-13 09:00:00+03', '2026-08-12 16:30:00+03', '2026-07-27 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'manual', 'noa.bar@studydemo.example, omer.dan@studydemo.example', NULL, NULL, NULL, NULL, NULL, 32, NULL, false),
  ('T-009', 'T-009', 'להטמיע טופס פתיחת קריאה בפורטל', 'טופס פתיחת קריאה עם שדות חובה, קבצים מצורפים ושיוך אוטומטי למחלקה.', (SELECT "ID" FROM "Status" WHERE "Name" = 'עליה לאוויר'), 'omer.dan@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-010'), '2026-07-20', '2026-09-24', '2026-07-20 09:00:00+03', NULL, '2026-09-17 17:10:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'omer.dan@studydemo.example, maya.cohen@studydemo.example, lior.golan@bluebird-demo.example, yael.mor@bluebird-demo.example', 'STUDY-THR-006', 'הבדיקות אושרו. המשימה עולה לאוויר בסוף השבוע.', 'high', NULL, 'NEW_TASK', 50, 'עלייה לאוויר מתוכננת בחלון תחזוקה בערב.', true),
  ('T-010', 'T-010', 'לעצב מסך מעקב סטטוס קריאות', 'מסך שבו הלקוח רואה את כל הקריאות שפתח, עם סינון לפי סטטוס ותאריך.', (SELECT "ID" FROM "Status" WHERE "Name" = 'אפיון'), 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-010'), '2026-09-08', '2026-10-10', '2026-09-08 09:00:00+03', NULL, '2026-09-08 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'manual', 'maya.cohen@studydemo.example, yael.mor@bluebird-demo.example', NULL, NULL, NULL, NULL, NULL, NULL, NULL, false),
  ('T-011', 'T-011', 'לשלוח התראות מייל על שינוי סטטוס קריאה', 'שליחת מייל אוטומטי ללקוח בכל שינוי סטטוס, באמצעות שירות שליחת מיילים חיצוני.', (SELECT "ID" FROM "Status" WHERE "Name" = 'ממתין לספק'), 'omer.dan@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-010'), '2026-08-24', '2026-10-08', '2026-08-24 09:00:00+03', NULL, '2026-09-05 09:25:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'omer.dan@studydemo.example, ops@cloud-host-demo.example', 'STUDY-THR-007', 'עברנו למצב המתנה לספק עד להגדרת הדומיין.', 'high', NULL, 'NEW_TASK', NULL, 'ממתינים להגדרת דומיין שולח אצל ספק האחסון.', false),
  ('T-012', 'T-012', 'לתקן באג בסינון קריאות לפי מחלקה', 'סינון לפי מחלקה מחזיר קריאות של מחלקות אחרות. הלקוח חסום בעבודה השוטפת.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'omer.dan@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-010'), '2026-09-16', '2026-09-22', '2026-09-16 09:00:00+03', NULL, '2026-09-21 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'critical'), 'email', 'omer.dan@studydemo.example, lior.golan@bluebird-demo.example', 'STUDY-THR-008', NULL, 'high', NULL, 'NEW_TASK', 10, NULL, false),
  ('T-013', 'T-013', 'להוסיף אימות שדות חובה בחשבוניות ספקים', 'בדיקה אוטומטית שכל שדות החובה קיימים בחשבונית לפני רישום, והפניית חסרים לטיפול ידני.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-020'), '2026-08-31', '2026-10-20', '2026-08-31 09:00:00+03', NULL, '2026-09-18 16:40:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'maya.cohen@studydemo.example, omer.dan@studydemo.example, yael.mor@bluebird-demo.example', 'STUDY-THR-009', 'הכלל עובד על חשבוניות מס. נשאר להשלים חשבוניות זיכוי.', 'high', NULL, 'NEW_TASK', 36, NULL, false),
  ('T-014', 'T-014', 'לתעד תהליך טיפול בחשבוניות שנדחו', 'תיאור התהליך שבו חשבונית שנדחתה חוזרת לספק או לגורם מטפל, כולל זמני טיפול מצופים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'draft'), 'maya.cohen@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-020'), NULL, NULL, '2026-09-19 09:00:00+03', NULL, '2026-09-19 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'low'), 'email', 'maya.cohen@studydemo.example, yael.mor@bluebird-demo.example', 'STUDY-THR-010', NULL, 'medium', 'needs-review', 'NEW_TASK', NULL, NULL, false),
  ('T-015', 'T-015', 'לבדוק ביצועי תהליך האימות בנפח חודשי מלא', 'הרצת התהליך על נפח חודשי מלא של חשבוניות ומדידת זמני ריצה וצווארי בקבוק.', (SELECT "ID" FROM "Status" WHERE "Name" = 'מושהה'), 'noa.bar@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-020'), '2026-09-02', '2026-11-30', '2026-09-02 09:00:00+03', NULL, '2026-09-15 13:30:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'manual', 'noa.bar@studydemo.example, lior.golan@bluebird-demo.example', NULL, 'הבדיקה מושהית עד שתהיה סביבת בדיקות ייעודית.', NULL, NULL, NULL, 20, 'מושהה עד להשלמת סביבת הבדיקות.', false),
  ('T-016', 'T-016', 'להכין סביבת בדיקות ללקוח', 'סביבה נפרדת עם נתוני דוגמה כדי שהלקוח יוכל לבדוק את תהליך האימות בעצמו.', (SELECT "ID" FROM "Status" WHERE "Name" = 'ממתין ללקוח'), 'omer.dan@studydemo.example', (SELECT "ID" FROM "Projects" WHERE "Code" = '020-020'), '2026-09-09', '2026-10-14', '2026-09-09 09:00:00+03', NULL, '2026-09-21 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'omer.dan@studydemo.example, yael.mor@bluebird-demo.example, lior.golan@bluebird-demo.example', 'STUDY-THR-011', NULL, 'high', NULL, 'NEW_TASK', 12, NULL, false);

-- ── Subtasks ──────────────────────────────────────────────────
INSERT INTO "Subtasks" ("Subtask_ID","Subject","Description","Status_ID","Owner","Task_ID","Start_Date","Due_Date","Created_At","Completed_At","Last_Updated","Priority","Source","Involved_People","Mail_Thread_ID","estimated_hours") VALUES
  ('T-017', 'לרכז רשימת שדות משתי המערכות', 'קבלת רשימת שדות מלאה מה-ERP ומהחנות.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'omer.dan@studydemo.example', 'T-001', '2026-08-03', '2026-08-10', '2026-08-03 09:00:00+03', '2026-08-09 14:00:00+03', '2026-08-09 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-001', 6),
  ('T-018', 'להגדיר כללי המרה לשדה המחיר', 'מטבע, מע״מ ועיגול בין המערכות.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'omer.dan@studydemo.example', 'T-001', '2026-08-24', '2026-09-18', '2026-08-24 09:00:00+03', NULL, '2026-08-24 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-001', 10),
  ('T-019', 'לקבל אישור לקוח על המיפוי הסופי', 'העברת מסמך המיפוי לאישור הלקוח.', (SELECT "ID" FROM "Status" WHERE "Name" = 'ממתין ללקוח'), 'maya.cohen@studydemo.example', 'T-001', '2026-09-14', '2026-09-26', '2026-09-14 09:00:00+03', NULL, '2026-09-14 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'maya.cohen@studydemo.example', 'STUDY-THR-001', 2),
  ('T-020', 'לכתוב סקריפט סנכרון מלאי', 'סקריפט שקורא כמויות מה-ERP ומעדכן את החנות.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בדיקה'), 'omer.dan@studydemo.example', 'T-002', '2026-08-17', '2026-09-10', '2026-08-17 09:00:00+03', NULL, '2026-08-17 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'manual', 'omer.dan@studydemo.example', NULL, 14),
  ('T-021', 'להגדיר התראה על כשל סנכרון', 'שליחת התראה לצוות כשהריצה הלילית נכשלת.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'omer.dan@studydemo.example', 'T-002', '2026-09-01', '2026-09-12', '2026-09-01 09:00:00+03', '2026-09-11 14:00:00+03', '2026-09-11 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'low'), 'manual', 'omer.dan@studydemo.example', NULL, 3),
  ('T-022', 'להקים חיבור מאובטח למקור הנתונים', 'הגדרת משתמש קריאה בלבד וחיבור מוצפן.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'noa.bar@studydemo.example', 'T-005', '2026-08-10', '2026-08-24', '2026-08-10 09:00:00+03', '2026-08-22 14:00:00+03', '2026-08-22 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'noa.bar@studydemo.example', 'STUDY-THR-004', 8),
  ('T-023', 'לפתח טעינה מצטברת של הזמנות', 'טעינה של רשומות חדשות ושונות בלבד, בלי טעינה מלאה בכל לילה.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'noa.bar@studydemo.example', 'T-005', '2026-08-25', '2026-10-01', '2026-08-25 09:00:00+03', NULL, '2026-08-25 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'noa.bar@studydemo.example', 'STUDY-THR-004', 24),
  ('T-024', 'לאכלס טבלת מימד מוצרים', 'טעינת קטלוג המוצרים והיררכיית קטגוריות.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'noa.bar@studydemo.example', 'T-008', '2026-07-20', '2026-08-05', '2026-07-20 09:00:00+03', '2026-08-04 14:00:00+03', '2026-08-04 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'manual', 'noa.bar@studydemo.example', NULL, 8),
  ('T-025', 'לאכלס טבלת עובדות מכירות', 'טעינת שורות הזמנה היסטוריות לשנה האחרונה.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'noa.bar@studydemo.example', 'T-008', '2026-07-27', '2026-08-12', '2026-07-27 09:00:00+03', '2026-08-11 14:00:00+03', '2026-08-11 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'manual', 'noa.bar@studydemo.example', NULL, 12),
  ('T-026', 'לבנות טופס עם ולידציות', 'שדות חובה, בדיקת פורמט וגודל קבצים מצורפים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'omer.dan@studydemo.example', 'T-009', '2026-07-20', '2026-08-14', '2026-07-20 09:00:00+03', '2026-08-13 14:00:00+03', '2026-08-13 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-006', 16),
  ('T-027', 'לחבר את הטופס למערכת הקריאות', 'יצירת קריאה במערכת השירות מכל שליחת טופס.', (SELECT "ID" FROM "Status" WHERE "Name" = 'עליה לאוויר'), 'omer.dan@studydemo.example', 'T-009', '2026-08-17', '2026-09-24', '2026-08-17 09:00:00+03', NULL, '2026-08-17 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-006', 14),
  ('T-028', 'לבצע בדיקות קבלה עם הלקוח', 'תרחישי בדיקה משותפים עם נציגי הלקוח.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בדיקה'), 'maya.cohen@studydemo.example', 'T-009', '2026-09-07', '2026-09-20', '2026-09-07 09:00:00+03', NULL, '2026-09-07 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'maya.cohen@studydemo.example', 'STUDY-THR-006', 6),
  ('T-029', 'לשחזר את הבאג בסביבת בדיקות', 'זיהוי התנאים שבהם הסינון מחזיר קריאות שגויות.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'omer.dan@studydemo.example', 'T-012', '2026-09-16', '2026-09-21', '2026-09-16 09:00:00+03', NULL, '2026-09-16 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-008', 3),
  ('T-030', 'לכתוב בדיקה אוטומטית למניעת חזרה', 'בדיקה שמוודאת שסינון לפי מחלקה מחזיר רק קריאות של אותה מחלקה.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פתיחה'), 'omer.dan@studydemo.example', 'T-012', '2026-09-21', '2026-09-24', '2026-09-21 09:00:00+03', NULL, '2026-09-21 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-008', 3),
  ('T-031', 'להגדיר רשימת שדות חובה לפי סוג חשבונית', 'טבלת כללים: חשבונית מס, זיכוי, חשבונית עסקה.', (SELECT "ID" FROM "Status" WHERE "Name" = 'בוצע'), 'maya.cohen@studydemo.example', 'T-013', '2026-08-31', '2026-09-11', '2026-08-31 09:00:00+03', '2026-09-10 14:00:00+03', '2026-09-10 14:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'maya.cohen@studydemo.example', 'STUDY-THR-009', 6),
  ('T-032', 'לפתח כלל דחייה אוטומטי', 'דחייה והפניה לטיפול ידני כשחסר שדה חובה.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פיתוח'), 'omer.dan@studydemo.example', 'T-013', '2026-09-14', '2026-10-10', '2026-09-14 09:00:00+03', NULL, '2026-09-14 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'high'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-009', 20),
  ('T-033', 'להעלות נתוני דוגמה אנונימיים', 'העלאת קובץ חשבוניות דוגמה לאחר הסרת פרטים מזהים.', (SELECT "ID" FROM "Status" WHERE "Name" = 'ממתין ללקוח'), 'omer.dan@studydemo.example', 'T-016', '2026-09-14', '2026-09-30', '2026-09-14 09:00:00+03', NULL, '2026-09-14 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'medium'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-011', 4),
  ('T-034', 'להקים משתמשי בדיקה', 'יצירת משתמשים לנציגי הלקוח בסביבת הבדיקות.', (SELECT "ID" FROM "Status" WHERE "Name" = 'פתיחה'), 'omer.dan@studydemo.example', 'T-016', '2026-09-21', '2026-10-07', '2026-09-21 09:00:00+03', NULL, '2026-09-21 09:00:00+03', (SELECT "ID" FROM "Priority" WHERE "Name" = 'low'), 'email', 'omer.dan@studydemo.example', 'STUDY-THR-011', 2);

-- ── Updates (comments and status changes) ─────────────────────
INSERT INTO "Updates" ("Task_ID","Subtask_ID","Update_Time","type","Description","Updated_By","Updated_At") VALUES
  ('T-001', NULL, '2026-08-12 10:20:00+03', 'comment', 'שלחנו את קובץ השדות מהחנות. שימו לב ששדה המחיר נשמר כולל מע״מ.', 'ron.avital@northwind-demo.example', '2026-08-12 10:20:00+03'),
  ('T-001', NULL, '2026-08-24 09:40:00+03', 'status_change', 'סיימנו את שלב האפיון והתחלנו בפיתוח כללי ההמרה.', 'maya.cohen@studydemo.example', '2026-08-24 09:40:00+03'),
  ('T-001', NULL, '2026-09-10 15:05:00+03', 'comment', 'נמצאו שלושה מוצרים עם מק״ט כפול בין המערכות. הועבר ללקוח לבירור.', 'omer.dan@studydemo.example', '2026-09-10 15:05:00+03'),
  (NULL, (SELECT "ID" FROM "Subtasks" WHERE "Subtask_ID" = 'T-018'), '2026-09-11 11:30:00+03', 'comment', 'כלל העיגול הוגדר. נשאר להגדיר התנהגות למחירי מבצע.', 'omer.dan@studydemo.example', '2026-09-11 11:30:00+03'),
  ('T-003', NULL, '2026-09-03 09:10:00+03', 'comment', 'זוהו 14 מוצרים עם כמות שלילית לאחר הסנכרון הראשון.', 'omer.dan@studydemo.example', '2026-09-03 09:10:00+03'),
  ('T-003', NULL, '2026-09-08 16:00:00+03', 'status_change', 'העברנו ללקוח רשימת מוצרים ונמתין לבירור מול המחסן שלהם.', 'omer.dan@studydemo.example', '2026-09-08 16:00:00+03'),
  ('T-005', NULL, '2026-08-19 13:45:00+03', 'comment', 'התקבלה גישה למקור הנתונים. מתחילים בפיתוח שכבת הביניים.', 'noa.bar@studydemo.example', '2026-08-19 13:45:00+03'),
  ('T-005', NULL, '2026-08-26 09:00:00+03', 'status_change', 'אושר תכנון הטבלאות ועברנו משלב אפיון לפיתוח.', 'noa.bar@studydemo.example', '2026-08-26 09:00:00+03'),
  (NULL, (SELECT "ID" FROM "Subtasks" WHERE "Subtask_ID" = 'T-023'), '2026-09-15 14:20:00+03', 'comment', 'הטעינה המצטברת עובדת על הזמנות. נשארו החזרות וביטולים.', 'noa.bar@studydemo.example', '2026-09-15 14:20:00+03'),
  ('T-006', NULL, '2026-09-09 10:00:00+03', 'comment', 'הפער הראשוני בין המערכות הוא כ-2% מסך המכירות החודשי.', 'noa.bar@studydemo.example', '2026-09-09 10:00:00+03'),
  ('T-006', NULL, '2026-09-14 12:15:00+03', 'comment', 'הדוחות שלנו לא כוללים החזרות. מצרפים את ההגדרה המדויקת.', 'tal.sharon@northwind-demo.example', '2026-09-14 12:15:00+03'),
  ('T-006', NULL, '2026-09-16 09:30:00+03', 'status_change', 'לאחר התאמת ההגדרה עברנו לשלב בדיקות מול הדוחות.', 'noa.bar@studydemo.example', '2026-09-16 09:30:00+03'),
  ('T-009', NULL, '2026-08-06 11:00:00+03', 'comment', 'מבקשים להוסיף שדה ''דחיפות'' בטופס.', 'yael.mor@bluebird-demo.example', '2026-08-06 11:00:00+03'),
  ('T-009', NULL, '2026-09-07 08:45:00+03', 'status_change', 'הפיתוח הושלם ועברנו לבדיקות קבלה.', 'omer.dan@studydemo.example', '2026-09-07 08:45:00+03'),
  ('T-009', NULL, '2026-09-17 17:10:00+03', 'status_change', 'הבדיקות אושרו. המשימה עולה לאוויר בסוף השבוע.', 'maya.cohen@studydemo.example', '2026-09-17 17:10:00+03'),
  (NULL, (SELECT "ID" FROM "Subtasks" WHERE "Subtask_ID" = 'T-028'), '2026-09-15 10:30:00+03', 'comment', 'נבדקו 8 מתוך 10 תרחישים. שני תרחישים נותרו לבדיקה.', 'lior.golan@bluebird-demo.example', '2026-09-15 10:30:00+03'),
  ('T-011', NULL, '2026-09-05 09:20:00+03', 'comment', 'הספק דורש אימות דומיין לפני שליחת מיילים מהכתובת של הלקוח.', 'omer.dan@studydemo.example', '2026-09-05 09:20:00+03'),
  ('T-011', NULL, '2026-09-05 09:25:00+03', 'status_change', 'עברנו למצב המתנה לספק עד להגדרת הדומיין.', 'omer.dan@studydemo.example', '2026-09-05 09:25:00+03'),
  ('T-013', NULL, '2026-09-02 14:00:00+03', 'comment', 'מצורפת רשימת שדות החובה לפי סוג חשבונית.', 'yael.mor@bluebird-demo.example', '2026-09-02 14:00:00+03'),
  ('T-013', NULL, '2026-09-14 10:10:00+03', 'status_change', 'הרשימה אושרה. מתחילים בפיתוח כלל הדחייה.', 'maya.cohen@studydemo.example', '2026-09-14 10:10:00+03'),
  (NULL, (SELECT "ID" FROM "Subtasks" WHERE "Subtask_ID" = 'T-032'), '2026-09-18 16:40:00+03', 'comment', 'הכלל עובד על חשבוניות מס. נשאר להשלים חשבוניות זיכוי.', 'omer.dan@studydemo.example', '2026-09-18 16:40:00+03'),
  ('T-015', NULL, '2026-09-04 11:00:00+03', 'comment', 'נבנה תסריט לבדיקת עומס על 10,000 חשבוניות.', 'noa.bar@studydemo.example', '2026-09-04 11:00:00+03'),
  ('T-015', NULL, '2026-09-15 13:30:00+03', 'status_change', 'הבדיקה מושהית עד שתהיה סביבת בדיקות ייעודית.', 'maya.cohen@studydemo.example', '2026-09-15 13:30:00+03');

-- ── Email metadata (synthetic e-mails behind the email-sourced tasks) ─
INSERT INTO "Email_Metadata" ("Task_ID","Subject","Sender","Recipients","Created_Date","Body","Thread_ID","approval_status") VALUES
  ('T-001', 'מיפוי שדות בין ה-ERP לחנות - נדרשת התחלה', 'ron.avital@northwind-demo.example', 'maya.cohen@studydemo.example; omer.dan@studydemo.example', '2026-08-03 08:50:00+03', 'שלום, אנחנו רוצים להתחיל במיפוי השדות בין מערכת ה-ERP לחנות. נא לתאם פגישת אפיון השבוע.', 'STUDY-THR-001', 'approved'),
  ('T-001', 'RE: מיפוי שדות בין ה-ERP לחנות - נדרשת התחלה', 'maya.cohen@studydemo.example', 'ron.avital@northwind-demo.example; omer.dan@studydemo.example', '2026-08-12 10:05:00+03', 'מצורף קובץ השדות. שימו לב ששדה המחיר נשמר כולל מע״מ.', 'STUDY-THR-001', 'approved'),
  ('T-003', 'חריגות מלאי שלילי אחרי הסנכרון', 'omer.dan@studydemo.example', 'tal.sharon@northwind-demo.example', '2026-09-03 09:00:00+03', 'בעקבות הסנכרון הראשון זוהו 14 מוצרים עם כמות שלילית. מצורפת רשימה, נשמח לבירור.', 'STUDY-THR-002', 'approved'),
  ('T-004', 'בקשה למדריך למשתמשי ניהול המלאי', 'ron.avital@northwind-demo.example', 'maya.cohen@studydemo.example', '2026-09-18 15:30:00+03', 'היי, האם אפשר להכין מדריך קצר לצוות שלנו על קריאת דוח הסנכרון הלילי?', 'STUDY-THR-003', 'pending'),
  ('T-005', 'צינור נתונים יומי ל-DWH - דרישות', 'ron.avital@northwind-demo.example', 'noa.bar@studydemo.example; omer.dan@studydemo.example', '2026-08-10 09:15:00+03', 'נדרש צינור טעינה יומי של הזמנות ולקוחות. יעד: הצגה להנהלה באמצע אוקטובר.', 'STUDY-THR-004', 'approved'),
  ('T-006', 'אימות נתוני מכירות מול הדוחות שלנו', 'tal.sharon@northwind-demo.example', 'noa.bar@studydemo.example', '2026-09-07 11:40:00+03', 'לפני שנעלה ללוחות המחוונים, נרצה שתאמתו את הסכומים מול דוחות ההנהלה החודשיים.', 'STUDY-THR-005', 'approved'),
  ('T-009', 'טופס פתיחת קריאה - דרישות ראשוניות', 'yael.mor@bluebird-demo.example', 'omer.dan@studydemo.example; maya.cohen@studydemo.example', '2026-07-20 09:00:00+03', 'מצורפת רשימת שדות לטופס פתיחת קריאה. נשמח לראות אב-טיפוס בתחילת אוגוסט.', 'STUDY-THR-006', 'approved'),
  ('T-011', 'התראות מייל - אימות דומיין שולח', 'ops@cloud-host-demo.example', 'omer.dan@studydemo.example', '2026-09-05 09:00:00+03', 'כדי לשלוח מיילים מהדומיין של הלקוח נדרש אימות רשומות DNS. ההוראות מצורפות.', 'STUDY-THR-007', 'approved'),
  ('T-012', 'דחוף: סינון לפי מחלקה מחזיר קריאות שגויות', 'lior.golan@bluebird-demo.example', 'omer.dan@studydemo.example', '2026-09-16 08:30:00+03', 'בפורטל הסינון לפי מחלקה מציג קריאות של מחלקות אחרות. הצוות שלנו חסום, נא טיפול דחוף.', 'STUDY-THR-008', 'approved'),
  ('T-013', 'אימות שדות חובה בחשבוניות ספקים', 'yael.mor@bluebird-demo.example', 'maya.cohen@studydemo.example', '2026-08-31 10:10:00+03', 'רוצים שהמערכת תבדוק שדות חובה בכל חשבונית לפני הרישום. מצורפת רשימת שדות ראשונית.', 'STUDY-THR-009', 'approved'),
  ('T-014', 'תיעוד תהליך לחשבוניות שנדחו', 'yael.mor@bluebird-demo.example', 'maya.cohen@studydemo.example', '2026-09-19 12:00:00+03', 'האם אפשר לקבל תיעוד קצר של מה קורה לחשבונית שנדחתה ואצל מי היא מגיעה?', 'STUDY-THR-010', 'pending'),
  ('T-016', 'סביבת בדיקות לתהליך האימות', 'lior.golan@bluebird-demo.example', 'omer.dan@studydemo.example', '2026-09-09 14:20:00+03', 'נשמח לסביבת בדיקות שבה נוכל להריץ חשבוניות דוגמה בלי להשפיע על הייצור.', 'STUDY-THR-011', 'approved');

-- ── Task status history (feeds the Gantt view) ───────────────
-- task rows: task_id = Tasks."ID"; subtask rows: task_id = Subtasks."ID" (numeric serial as text)
INSERT INTO "Task_Status_History" ("task_id","task_type","status_id","start_date","end_date")
SELECT h.task_id, 'task', s."ID", h.start_date::date, h.end_date::date FROM (VALUES
  ('T-001', 'פתיחה', '2026-08-03', '2026-08-05'),
  ('T-001', 'אפיון', '2026-08-05', '2026-08-24'),
  ('T-001', 'פיתוח', '2026-08-24', NULL),
  ('T-002', 'פתיחה', '2026-08-17', '2026-08-19'),
  ('T-002', 'פיתוח', '2026-08-19', '2026-09-10'),
  ('T-002', 'בדיקה', '2026-09-10', NULL),
  ('T-003', 'פתיחה', '2026-09-01', '2026-09-03'),
  ('T-003', 'פיתוח', '2026-09-03', '2026-09-08'),
  ('T-003', 'ממתין ללקוח', '2026-09-08', NULL),
  ('T-004', 'draft', '2026-09-18', NULL),
  ('T-005', 'פתיחה', '2026-08-10', '2026-08-12'),
  ('T-005', 'אפיון', '2026-08-12', '2026-08-26'),
  ('T-005', 'פיתוח', '2026-08-26', NULL),
  ('T-006', 'פתיחה', '2026-09-07', '2026-09-09'),
  ('T-006', 'פיתוח', '2026-09-09', '2026-09-16'),
  ('T-006', 'בדיקה', '2026-09-16', NULL),
  ('T-007', 'פתיחה', '2026-09-14', '2026-09-16'),
  ('T-007', 'אפיון', '2026-09-16', NULL),
  ('T-008', 'פתיחה', '2026-07-13', '2026-07-15'),
  ('T-008', 'אפיון', '2026-07-15', '2026-07-27'),
  ('T-008', 'פיתוח', '2026-07-27', '2026-08-07'),
  ('T-008', 'בדיקה', '2026-08-07', '2026-08-12'),
  ('T-008', 'בוצע', '2026-08-12', NULL),
  ('T-009', 'פתיחה', '2026-07-20', '2026-07-22'),
  ('T-009', 'אפיון', '2026-07-22', '2026-08-03'),
  ('T-009', 'פיתוח', '2026-08-03', '2026-09-07'),
  ('T-009', 'בדיקה', '2026-09-07', '2026-09-17'),
  ('T-009', 'עליה לאוויר', '2026-09-17', NULL),
  ('T-010', 'פתיחה', '2026-09-08', '2026-09-10'),
  ('T-010', 'אפיון', '2026-09-10', NULL),
  ('T-011', 'פתיחה', '2026-08-24', '2026-08-26'),
  ('T-011', 'פיתוח', '2026-08-26', '2026-09-05'),
  ('T-011', 'ממתין לספק', '2026-09-05', NULL),
  ('T-012', 'פתיחה', '2026-09-16', '2026-09-17'),
  ('T-012', 'פיתוח', '2026-09-17', NULL),
  ('T-013', 'פתיחה', '2026-08-31', '2026-09-02'),
  ('T-013', 'אפיון', '2026-09-02', '2026-09-14'),
  ('T-013', 'פיתוח', '2026-09-14', NULL),
  ('T-014', 'draft', '2026-09-19', NULL),
  ('T-015', 'פתיחה', '2026-09-02', '2026-09-04'),
  ('T-015', 'פיתוח', '2026-09-04', '2026-09-15'),
  ('T-015', 'מושהה', '2026-09-15', NULL),
  ('T-016', 'פתיחה', '2026-09-09', '2026-09-14'),
  ('T-016', 'ממתין ללקוח', '2026-09-14', NULL)
) AS h(task_id, status_name, start_date, end_date)
JOIN "Status" s ON s."Name" = h.status_name;

INSERT INTO "Task_Status_History" ("task_id","task_type","status_id","start_date","end_date")
SELECT sb."ID"::text, 'subtask', s."ID", h.start_date::date, h.end_date::date FROM (VALUES
  ('T-017', 'פתיחה', '2026-08-03', '2026-08-05'),
  ('T-017', 'פיתוח', '2026-08-05', '2026-08-09'),
  ('T-017', 'בוצע', '2026-08-09', NULL),
  ('T-018', 'פתיחה', '2026-08-24', '2026-08-28'),
  ('T-018', 'פיתוח', '2026-08-28', NULL),
  ('T-019', 'פתיחה', '2026-09-14', '2026-09-18'),
  ('T-019', 'ממתין ללקוח', '2026-09-18', NULL),
  ('T-020', 'פתיחה', '2026-08-17', '2026-08-21'),
  ('T-020', 'בדיקה', '2026-08-21', NULL),
  ('T-021', 'פתיחה', '2026-09-01', '2026-09-03'),
  ('T-021', 'פיתוח', '2026-09-03', '2026-09-11'),
  ('T-021', 'בוצע', '2026-09-11', NULL),
  ('T-022', 'פתיחה', '2026-08-10', '2026-08-12'),
  ('T-022', 'פיתוח', '2026-08-12', '2026-08-22'),
  ('T-022', 'בוצע', '2026-08-22', NULL),
  ('T-023', 'פתיחה', '2026-08-25', '2026-08-29'),
  ('T-023', 'פיתוח', '2026-08-29', NULL),
  ('T-024', 'פתיחה', '2026-07-20', '2026-07-22'),
  ('T-024', 'פיתוח', '2026-07-22', '2026-08-04'),
  ('T-024', 'בוצע', '2026-08-04', NULL),
  ('T-025', 'פתיחה', '2026-07-27', '2026-07-29'),
  ('T-025', 'פיתוח', '2026-07-29', '2026-08-11'),
  ('T-025', 'בוצע', '2026-08-11', NULL),
  ('T-026', 'פתיחה', '2026-07-20', '2026-07-22'),
  ('T-026', 'פיתוח', '2026-07-22', '2026-08-13'),
  ('T-026', 'בוצע', '2026-08-13', NULL),
  ('T-027', 'פתיחה', '2026-08-17', '2026-08-21'),
  ('T-027', 'עליה לאוויר', '2026-08-21', NULL),
  ('T-028', 'פתיחה', '2026-09-07', '2026-09-11'),
  ('T-028', 'בדיקה', '2026-09-11', NULL),
  ('T-029', 'פתיחה', '2026-09-16', '2026-09-20'),
  ('T-029', 'פיתוח', '2026-09-20', NULL),
  ('T-030', 'פתיחה', '2026-09-21', NULL),
  ('T-031', 'פתיחה', '2026-08-31', '2026-09-02'),
  ('T-031', 'פיתוח', '2026-09-02', '2026-09-10'),
  ('T-031', 'בוצע', '2026-09-10', NULL),
  ('T-032', 'פתיחה', '2026-09-14', '2026-09-18'),
  ('T-032', 'פיתוח', '2026-09-18', NULL),
  ('T-033', 'פתיחה', '2026-09-14', '2026-09-18'),
  ('T-033', 'ממתין ללקוח', '2026-09-18', NULL),
  ('T-034', 'פתיחה', '2026-09-21', NULL)
) AS h(subtask_id, status_name, start_date, end_date)
JOIN "Subtasks" sb ON sb."Subtask_ID" = h.subtask_id
JOIN "Status" s ON s."Name" = h.status_name;

-- ================================================================
-- Sanity check (optional): expected 2 / 4 / 16 / 18 / 23 / 12
-- SELECT (SELECT count(*) FROM "Customers")  AS customers,
--        (SELECT count(*) FROM "Projects")   AS projects,
--        (SELECT count(*) FROM "Tasks")      AS tasks,
--        (SELECT count(*) FROM "Subtasks")   AS subtasks,
--        (SELECT count(*) FROM "Updates")    AS updates,
--        (SELECT count(*) FROM "Email_Metadata") AS emails;
-- ================================================================
