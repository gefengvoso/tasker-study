// Playwright E2E tests for the 5 course screens (plan step 7).
//
//   DATABASE_URL=postgres://... DATABASE_SSL=false npm test   -> report in playwright-report/
//
// Starts two local servers: the real API (server/) on :3000 and the page under
// test on :8080 (index.html with supabase-js replaced by a mock fed from the same
// database). Use a throwaway database with supabase/01-07 loaded, never the
// shared Supabase project: the tests create and delete rows.
const { defineConfig, devices } = require('@playwright/test');

const DB = process.env.DATABASE_URL || 'postgres://postgres:postgres@localhost:5432/postgres';
if (/supabase\.(co|com)/.test(DB) && process.env.E2E_ALLOW_REMOTE !== '1') {
  throw new Error('DATABASE_URL points at Supabase. Run the E2E tests against a local/CI Postgres.');
}
process.env.DATABASE_URL = DB;

module.exports = defineConfig({
  testDir: './specs',
  globalSetup: require.resolve('./support/global-setup'),
  globalTeardown: require.resolve('./support/global-teardown'),
  fullyParallel: false,
  workers: 1,                       // one shared database
  retries: process.env.CI ? 1 : 0,
  timeout: 30_000,
  expect: { timeout: 10_000 },
  reporter: [['list'], ['html', { open: 'never', outputFolder: 'playwright-report' }]],
  use: {
    baseURL: 'http://localhost:8080',
    locale: 'he-IL',
    timezoneId: 'Asia/Jerusalem',
    screenshot: 'only-on-failure',
    trace: 'off',
    launchOptions: process.env.PW_CHROMIUM_PATH ? { executablePath: process.env.PW_CHROMIUM_PATH } : {},
  },
  projects: [{ name: 'chromium', use: { ...devices['Desktop Chrome'], viewport: { width: 1440, height: 900 } } }],
  webServer: [
    {
      command: 'node ../../server/src/index.js',
      url: 'http://localhost:3000/api/health',
      reuseExistingServer: !process.env.CI,
      env: {
        DATABASE_URL: DB,
        DATABASE_SSL: process.env.DATABASE_SSL || 'false',
        JWT_SECRET: process.env.JWT_SECRET || 'e2e-secret',
        CORS_ORIGIN: 'http://localhost:8080',
        PORT: '3000',
      },
    },
    {
      command: 'node support/static-server.js',
      url: 'http://localhost:8080/__health',
      reuseExistingServer: !process.env.CI,
      env: { PORT: '8080' },
    },
  ],
});
