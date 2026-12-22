# E2E tests (Playwright)

End-to-end tests for the 5 course screens, in a real browser, against the real API server.

| Spec | Screen | What it checks |
|---|---|---|
| `01-login.spec.js` | Login | No token → login screen; client validation (empty fields, bad e-mail); wrong password → 401 from the server; valid login stores a JWT; a forged JWT is refused (401) and the user is sent back to login |
| `02-tasks.spec.js` | Task list + new task | The list matches `GET /api/tasks`; new-task validation (subject, project, due before start) blocks the request; a valid task is created (`POST`, 201); edit with an empty subject is blocked, a valid edit is saved (`PUT`); delete (`DELETE`, 204, then 404) |
| `03-hours.spec.js` | Time report + hours summary | A report under 15 minutes is blocked; a valid report is saved (`POST /api/time-reports`, 201); the hours summary shows the totals of `GET /api/reports/hours` |

## How it runs

`playwright.config.js` starts two local servers:

- the API (`server/`) on `:3000`, connected to the test database;
- the page under test on `:8080`: `index.html` with supabase-js replaced by `support/supabase-mock.js`, filled with a snapshot of the same database (`support/build-site.js`). The 5 course screens use the real API; the other screens read the snapshot.

Before the tests, `support/global-setup.js` creates the E2E user (`sp_create_app_user`) and builds the page. Every row the tests create starts with `E2E `, and `global-teardown.js` deletes those rows and the user.

## Run locally

Needs a throwaway Postgres with `supabase/01, 02, 03, 05, 06, 07` loaded (never the shared Supabase project; the config refuses a Supabase URL).

```bash
cd server && npm ci && cd ../tests/e2e
npm ci && npx playwright install chromium
DATABASE_URL=postgres://postgres:postgres@localhost:5432/postgres DATABASE_SSL=false npm test
npm run report        # opens the HTML report
```

In GitHub Actions (`.github/workflows/e2e.yml`) the same run happens on every PR, and the HTML report is attached to the run as the `playwright-report` artifact.
