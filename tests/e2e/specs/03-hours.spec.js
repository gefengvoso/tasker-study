// Input screen 2 (time report, POST /api/time-reports) and
// output screen 2 (hours summary, GET /api/reports/hours).
const { test, expect } = require('@playwright/test');
const { tid, login, apiGet, setTime, token } = require('../support/app');
const { PREFIX, API } = require('../support/env');

test.describe.configure({ mode: 'serial' });

const SUBJECT = `${PREFIX}hours task ${Date.now()}`;
const DESC = `${PREFIX}report ${Date.now()}`;
let taskId;

test.beforeAll(async ({ browser, request }) => {
  // A task to report on, created through the API
  const page = await browser.newPage();
  await login(page);
  const { tasks } = await (await apiGet(request, page, '/api/tasks')).json();
  const res = await request.post(`${API}/api/tasks`, {
    headers: { Authorization: `Bearer ${await token(page)}` },
    data: { subject: SUBJECT, project_id: tasks.find(t => t.project_id).project_id },
  });
  taskId = (await res.json()).task_id;
  await page.close();
});

async function openTimeReport(page) {
  await page.evaluate(() => showScreen('my-hours'));
  await page.getByRole('button', { name: 'דיווח שעות' }).first().click();
  await expect(page.locator('#wht-log-modal')).toBeVisible();
  await page.fill(tid('wht-log-task-search'), SUBJECT);
  await page.locator('#wht-log-task-dropdown').getByText(SUBJECT).click();
  await expect(page.locator('#wht-log-task')).toHaveValue(taskId);
}

test.beforeEach(async ({ page }) => { await login(page); });

test('time report: a duration under 15 minutes is blocked', async ({ page }) => {
  await openTimeReport(page);
  await setTime(page, 'wht-log-start', '10:00');
  await setTime(page, 'wht-log-end', '10:05');
  await page.click(tid('wht-log-save'));
  await expect(page.locator(tid('err-wht-log-end'))).toHaveText('משך הדיווח חייב להיות בין רבע שעה ל-24 שעות');
});

test('time report: a valid report is saved through the API', async ({ page }) => {
  await openTimeReport(page);
  await setTime(page, 'wht-log-start', '09:00');
  await setTime(page, 'wht-log-end', '11:30');
  await page.fill(tid('wht-log-desc'), DESC);
  const [res] = await Promise.all([
    page.waitForResponse(r => r.url().endsWith('/api/time-reports')),
    page.click(tid('wht-log-save')),
  ]);
  expect(res.status()).toBe(201);
  await expect(page.locator('#wht-log-modal')).toHaveClass(/\bhidden\b/);   // closed
});

test('hours summary shows the API totals for the period', async ({ page, request }) => {
  const today = new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Jerusalem' });
  const from = `${today.slice(0, 7)}-01`;
  const [res] = await Promise.all([
    page.waitForResponse(r => r.url().includes('/api/reports/hours')),
    page.evaluate(() => showScreen('hour-reports')),
  ]);
  expect(res.status()).toBe(200);
  const body = await res.json();
  expect(body.total_hours).toBeGreaterThanOrEqual(2.5);

  await expect(page.locator(tid('hours-summary-total'))).toHaveText(body.total_hours.toFixed(2));
  await expect(page.locator(tid('hours-summary-row'))).toHaveCount(body.rows.length);

  // the same numbers straight from the API
  const direct = await (await apiGet(request, page, `/api/reports/hours?from=${from}&to=${today}`)).json();
  expect(direct.total_hours).toBe(body.total_hours);
});
