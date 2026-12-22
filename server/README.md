# Tasker API (server/)

Node.js + Express REST API for the Tasker study project. It covers implementation-stage
requirements 4 (REST API with full CRUD), 5 (login + JWT with `jsonwebtoken` + protected
routes) and the server side of 1–2 (screens that work through Stored Procedures).

Every route calls a Stored Procedure or query function from `supabase/05_procedures.sql`
/ `06_app_users.sql` through the `pg` library. The server never writes to tables directly.

## Routes

| Method | Path | Auth | Stored Procedure | Notes |
|---|---|---|---|---|
| GET | `/api/health` | – | `SELECT 1` | DB connectivity check (Render health check) |
| POST | `/api/auth/login` | – | `sp_get_user_by_email`, `sp_record_login` | `{email, password}` → `{token, user}` (bcrypt check, JWT `HS256`, 8h) |
| GET | `/api/auth/me` | JWT | – | The user inside the token |
| GET | `/api/tasks` | JWT | `sp_get_tasks` | Filters: `customer`, `project`, `status`, `priority`, `owner`, `q`, `include_drafts`, `include_closed` |
| GET | `/api/tasks/:id` | JWT | `sp_get_task_by_id` | 404 if missing |
| POST | `/api/tasks` | JWT | `sp_create_task` | 201 + `Location` header |
| PUT | `/api/tasks/:id` | JWT | `sp_update_task` | Missing fields keep their value; `null` clears |
| PATCH | `/api/tasks/:id/status` | JWT | `sp_apply_status_update` | `{status_id, note}` |
| DELETE | `/api/tasks/:id` | JWT | `sp_delete_task` | 204 |
| POST | `/api/time-reports` | JWT | `sp_add_time_report` | `{date, start_time, end_time, task_id \| subtask_id, description}` |
| GET | `/api/reports/hours` | JWT | `sp_get_hours_summary` | `from`, `to`, `project` |
| POST | `/api/ingest/email` | `X-Ingest-Key` | `sp_ingest_email` → AI → `sp_create_task_draft` / `sp_add_subtask` / `sp_apply_status_update` / `sp_add_update`, `sp_log_prompt`, `sp_log_api_usage` | Called by `gmail/Code.gs`. See "E-mail intake" |
| GET | `/api/drafts` | JWT | `sp_get_drafts` | Medium/low-confidence AI results waiting for review |
| POST | `/api/drafts/:id/approve` | JWT | `sp_approve_draft` | Body: final field values → `{accuracy}` (share of the 5 AI fields kept) |
| POST | `/api/drafts/:id/reject` | JWT | `sp_reject_draft` | Deletes the draft, logs the rejection |

Errors are JSON `{ error, details? }`: 400 validation (with per-field `details`),
401 missing/invalid/expired token or wrong login, 404 not found, 409 duplicate.
Validation runs twice: here (`src/validate.js`) and again inside the procedures.

## E-mail intake (AI, plan step 5)

Gmail → Apps Script (`gmail/Code.gs`, every 5 minutes) → `POST /api/ingest/email` → Gemini → Stored Procedures.

1. `sp_ingest_email` stores the mail; duplicates (same Message-ID) and ignore rules stop here.
2. `sp_find_task_by_thread` + `sp_get_ai_context` give the model the thread's task, projects, priorities, statuses and open tasks.
3. The model (`src/ai`, `AI_PROVIDER=gemini` by default, `claude` optional) answers one JSON object: type, confidence, ids, subject, description, due date. Ids it made up are dropped (`src/ai/prompt.js`).
4. High confidence is applied right away (new open task, subtask, status change or comment). Medium/low confidence becomes a draft for review in "טיוטות", also when the AI pointed at an existing task.
5. Every call is logged: tokens in `API_Usage_Logs`, the AI answer in `PromptLogs` (accuracy is filled in when a draft is approved). These feed the Power BI views.

Environment: `INGEST_API_KEY` (Render generates it; copy it to the script's properties), `GEMINI_API_KEY` (Google AI Studio), `GEMINI_MODEL` (default `gemini-3.5-flash-lite`).

## Run locally

```bash
cd server
cp .env.example .env      # fill DATABASE_URL (Supabase session pooler) and JWT_SECRET
npm install
npm run dev               # http://localhost:3000/api/health
```

The login user comes from `app_users`; create one with
`CALL sp_create_app_user(NULL, '<email>', '<password>', 'Name', 'admin');` (see `supabase/06_app_users.sql`).

## Tests

`test/api.test.js` (node:test + supertest) runs 9 scenarios end to end: 401 without/with a
bad or expired token, login validation and JWT claims, list + filters, full CRUD + status,
time report + hours summary, 404 / bad JSON. It needs a Postgres with `supabase/01–07` loaded
and creates/deletes its own rows. **Never point it at the shared Supabase project.**

```bash
DATABASE_URL=postgres://postgres:postgres@localhost:5432/postgres DATABASE_SSL=false JWT_SECRET=test npm test
```

GitHub Actions (`.github/workflows/api-tests.yml`) runs the same tests on every PR against a
throwaway Postgres built from the SQL files.

## Postman

Import `postman/Tasker.postman_collection.json`, set the collection variables `baseUrl`,
`email`, `password`, then run **Auth / Login** (it saves the token) and the **Tasks (CRUD)**
folder in order. It includes the 401-without-token and 400-validation calls for the demo.
"Add time report" writes a real row against task T-001.

## Deploy (Render, plan step 3)

`render.yaml` at the repo root is a Render Blueprint: Render → New → Blueprint → this repo.
Enter `DATABASE_URL` when asked (Supabase → Connect → **Session pooler** string, which works
over IPv4); `JWT_SECRET` is generated by Render. The free plan sleeps after 15 minutes idle,
so open `/api/health` a few minutes before the presentation.
