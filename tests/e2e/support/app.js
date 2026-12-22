// Page helpers shared by the specs.
const { expect } = require('@playwright/test');
const { E2E_EMAIL, E2E_PASSWORD, API } = require('./env');

const tid = id => `[data-testid="${id}"]`;

async function login(page) {
  await page.goto('/');
  await page.fill(tid('login-email'), E2E_EMAIL);
  await page.fill(tid('login-password'), E2E_PASSWORD);
  await page.click(tid('login-submit'));
  await expect(page.locator(tid('task-row')).first()).toBeVisible();
}

const token = page => page.evaluate(() => localStorage.getItem('tasker_jwt'));

/** Calls the API with the page's JWT (to check what the UI saved). */
async function apiGet(request, page, path) {
  return request.get(API + path, { headers: { Authorization: `Bearer ${await token(page)}` } });
}

/** The time fields use a custom clock picker; set the hidden value it fills in. */
async function setTime(page, fieldId, hhmm) {
  await page.evaluate(([id, v]) => { document.getElementById(id).value = v; tcpSetDisplayVal(id, v); }, [fieldId, hhmm]);
}

module.exports = { tid, login, token, apiGet, setTime };
