# Email Task Manager — Academic Study Copy

Study copy of a task-management web app ("Tasker") that turns e-mails into tasks. It runs against its
**own Supabase project (`tasker-study`)** and contains **only fictional data** (no real people, e-mail
addresses, customers or business data). No Claude account and no Outlook account are connected.

**Status:** database scripts executed on the `tasker-study` Supabase project; login and the dummy data
verified in the running app.

## Live site

https://tasker-study.gefengvoso.workers.dev/ (Cloudflare Workers, static assets). Every push to `main`
is built and deployed automatically by Cloudflare Workers Builds.

## Repo layout

```
supabase/
  01_schema.sql              all tables, indexes, function, RLS policies (no data)
  02_seed_lookups.sql        Status, Priority, placeholder Prompt, 1 sample ignore-rule
  03_seed_dummy_data.sql     2 customers, 4 projects, 16 tasks, 18 subtasks, 23 updates, 12 e-mails, Gantt history
  04_reset_dummy_data.sql    optional: wipe data (keeps lookups) so 03 can be re-run
  05_procedures.sql          Stored Procedures (writes, CALL) + query functions (reads) used by the API server
  06_app_users.sql           app_users table (bcrypt hashes) + login lookup for our own JWT login
  07_bi_views.sql            v_bi_* reporting views for Power BI
server/                      REST API (Node + Express + JWT) over the Stored Procedures, see server/README.md
index.html                   the web app (sanitized copy: placeholders instead of the real Supabase URL/key)
manifest.json, Docs/           app manifest and logo/icon images used by index.html
```

## Quick start for classmates / reviewers

Two ways to use this repo:

**A. Use the shared study database (read the data, click around)**
1. Get the study login (e-mail + password) from the project owner. It is deliberately *not* in this repo.
2. `python -m http.server 8080` inside this folder, then open `http://localhost:8080/index.html`.
3. Log in. You should see 16 tasks in 4 projects, 2 drafts in the Review Queue and a populated Gantt.

**B. Build your own copy** (your own Supabase project, free tier is enough)
Follow *Setup* below: run the three SQL files, add your own login user, paste your URL/key in `index.html`.

## Setup (about 5 minutes)

1. **Create a Supabase project** (or restore the paused `email-task-manager-study` one and use a clean DB).
2. **SQL Editor** -> run the files **in order**: `01` -> `02` -> `03`. Each is one paste + Run.
   `01` and `02` are safe to run twice. `03` refuses to run if Tasks/Projects already contain rows
   (use `04` first).
   Then run `05` -> `06` -> `07` (all safe to run twice; they add routines, one table and views,
   and change no existing data). Create the API login user with
   `CALL sp_create_app_user(NULL, '<email>', '<password>', 'Demo User', 'admin');`
3. **Create a login user:** Authentication -> Users -> *Add user* -> e-mail + password,
   tick **Auto Confirm User**. The app signs in with e-mail + password, and every table is
   readable only by the `authenticated` role (same as the work project).
   Do **not** commit these credentials to GitHub.
4. **Point the app at the new project:** in `index.html` (lines 1947-1948) replace the two
   placeholders `YOUR-PROJECT-REF` / `YOUR_SUPABASE_PUBLISHABLE_KEY` with the values from
   Project Settings -> API. The publishable key is safe to commit; the DB is protected by the
   login + RLS.
5. Serve the folder (`python -m http.server 8080`) and open `http://localhost:8080/index.html`.

## Is a Python file required?

**No.** Everything needed for the database is plain SQL that runs in the Supabase SQL Editor.
The Python code in the work project (`Script/`) is the Outlook -> Claude -> Supabase pipeline;
without Outlook and a Claude API key it has nothing to do, so leave it out of the study repo.
(`Script/server.py` is also legacy Google-Sheets code.) If you ever want scripted seeding, a
small `seed.py` would belong next to the SQL in `supabase/` — but it is not needed.

## What the dummy data covers

| Project | Task with subtasks + updates | Subtasks only | Updates only | Neither |
|---|---|---|---|---|
| 010-010 Inventory sync (ERP <-> web shop) | T-001 | T-002 | T-003 | T-004 (draft) |
| 010-020 Sales data warehouse | T-005 | T-008 | T-006 | T-007 |
| 020-010 Service-call portal | T-009 | T-012 | T-011 | T-010 |
| 020-020 Invoice validation automation | T-013 | T-016 | T-015 | T-014 (draft) |

- Drafts T-004 and T-014 (`needs-review`, e-mail `pending`) fill the **Review Queue** screen.
- Statuses cover draft, open, waiting-for-customer/vendor, on-hold, live and done; priorities cover
  critical -> low; T-003 and T-012 are overdue/near-due on purpose. Dates are anchored around 2026-09-21.
- Task and subtask status history is included so the **Gantt** screen has data.
- Not seeded (empty on purpose): time reports, holidays, saved views, report templates, API usage logs.

## Known limits of the study copy

- The **Executive Summary / AI summary** and **Send report now** buttons call a local Python server
  (`localhost:5002`) that is not part of this repo, and need a Claude API key anyway. They will show
  an error; everything else (Tasks, Review Queue, Gantt, Customers & Projects, Settings) works
  against Supabase alone.
- The app pulls Tailwind, fonts and supabase-js from public CDNs, so it needs internet access.

## Keep the study repo clean

Create a **new** repo from this `study-project/` folder only. Do not add `Script/config.py`,
`Archive/`, `.claude/`, `Docs/` or `Examples/` from the work project (credentials / real business
material). Sanitizing already done in `index.html`: Supabase URL/key -> placeholders, personal
display name -> `Demo User`, owner e-mail -> `demo.user@studydemo.example`, company name in the
header -> `Study Project`.

## Front end and the API

Five screens go through the REST API with a JWT: login, the task list (edit and delete), new task, time report and the hours summary in "דיווחי שעות". Every other screen still reads Supabase directly.

- Login signs in to the API first (JWT kept in `localStorage` as `tasker_jwt`) and then to Supabase with the same e-mail and password. The user must exist in both `app_users` and Supabase Auth.
- API address: `http://localhost:3000` when the page runs on localhost, otherwise `https://tasker-api-742o.onrender.com`. Override with `?api=<url>` (remembered in the browser); `?api=reset` goes back to the default.
- Forms validate in the browser and show server validation errors next to the field. Test hooks use `data-testid`.
