// Main screen + input screen 1: task list, new task (POST), edit (PUT), delete (DELETE).
const { test, expect } = require('@playwright/test');
const { tid, login, apiGet } = require('../support/app');
const { PREFIX } = require('../support/env');

test.describe.configure({ mode: 'serial' });

const SUBJECT = `${PREFIX}new task ${Date.now()}`;
let taskId;

test.beforeEach(async ({ page }) => { await login(page); });

test('the list shows the tasks from GET /api/tasks', async ({ page, request }) => {
  const res = await apiGet(request, page, '/api/tasks');
  const { count } = await res.json();
  await expect(page.locator(tid('task-row'))).toHaveCount(count);
});

test('new task: client validation blocks bad input', async ({ page }) => {
  await page.click(tid('new-task-btn'));
  await page.fill(tid('nt-subject'), '');
  await page.fill(tid('nt-start'), '2027-02-10');
  await page.fill(tid('nt-due'), '2027-02-01');
  let posted = false;
  page.on('request', r => { if (r.method() === 'POST' && r.url().endsWith('/api/tasks')) posted = true; });
  await page.click(tid('nt-submit'));
  await expect(page.locator(tid('err-nt-subject'))).toHaveText('נושא הוא שדה חובה');
  await expect(page.locator(tid('err-nt-project'))).toHaveText('יש לבחור פרויקט');
  await expect(page.locator(tid('err-nt-due'))).toHaveText('תאריך היעד לפני תאריך ההתחלה');
  expect(posted).toBe(false);
});

test('new task: a valid task is created through the API', async ({ page, request }) => {
  await page.click(tid('new-task-btn'));
  await page.fill(tid('nt-subject'), SUBJECT);
  await page.selectOption(tid('nt-project'), { index: 1 });
  await page.fill(tid('nt-start'), '2027-01-01');
  await page.fill(tid('nt-due'), '2027-01-31');
  const [res] = await Promise.all([
    page.waitForResponse(r => r.request().method() === 'POST' && r.url().endsWith('/api/tasks')),
    page.click(tid('nt-submit')),
  ]);
  expect(res.status()).toBe(201);
  taskId = (await res.json()).task_id;
  expect(taskId).toMatch(/^T-\d+$/);

  const row = page.locator(`${tid('task-row')}[data-task-id="${taskId}"]`);
  await expect(row).toBeVisible();
  const saved = await (await apiGet(request, page, `/api/tasks/${taskId}`)).json();
  expect(saved.subject).toBe(SUBJECT);
  expect(saved.due_date).toBe('2027-01-31');
  expect(saved.source).toBe('manual');
});

test('edit: empty subject is blocked, a valid change is saved', async ({ page, request }) => {
  await page.locator(`${tid('task-row')}[data-task-id="${taskId}"]`).click();
  const subject = page.locator(`#tt-sub-${taskId}`);
  await subject.fill('');
  await page.click(tid('task-save'));
  await expect(page.locator(tid(`err-tt-sub-${taskId}`))).toHaveText('נושא הוא שדה חובה');

  await subject.fill(`${SUBJECT} (edited)`);
  const [res] = await Promise.all([
    page.waitForResponse(r => r.request().method() === 'PUT' && r.url().endsWith(`/api/tasks/${taskId}`)),
    page.click(tid('task-save')),
  ]);
  expect(res.status()).toBe(200);
  const saved = await (await apiGet(request, page, `/api/tasks/${taskId}`)).json();
  expect(saved.subject).toBe(`${SUBJECT} (edited)`);
});

test('delete: the task leaves the list and the API', async ({ page, request }) => {
  page.once('dialog', d => d.accept());
  const row = page.locator(`${tid('task-row')}[data-task-id="${taskId}"]`);
  await row.hover();
  const [res] = await Promise.all([
    page.waitForResponse(r => r.request().method() === 'DELETE'),
    row.locator(tid('task-delete')).click({ force: true }),
  ]);
  expect(res.status()).toBe(204);
  await expect(row).toHaveCount(0);
  expect((await apiGet(request, page, `/api/tasks/${taskId}`)).status()).toBe(404);
});
