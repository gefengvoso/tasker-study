// Screen 1 of 5: login (JWT from the API) + protected access.
const { test, expect } = require('@playwright/test');
const { tid, login, token } = require('../support/app');
const { E2E_EMAIL } = require('../support/env');

test.describe('login', () => {
  test('without a token the app shows the login screen', async ({ page }) => {
    await page.goto('/');
    await expect(page.locator('#screen-login')).toBeVisible();
    await expect(page.locator(tid('task-row'))).toHaveCount(0);
  });

  test('client validation: empty fields and a bad e-mail', async ({ page }) => {
    await page.goto('/');
    await page.fill(tid('login-email'), '');
    await page.fill(tid('login-password'), '');
    await page.click(tid('login-submit'));
    await expect(page.locator(tid('err-login-email'))).toHaveText('נא להזין כתובת אימייל תקינה');
    await expect(page.locator(tid('err-login-password'))).toHaveText('נא להזין סיסמה');
    await expect(page.locator(tid('login-email'))).toHaveAttribute('aria-invalid', 'true');

    await page.fill(tid('login-email'), 'not-an-email');
    await page.fill(tid('login-password'), 'x');
    await page.click(tid('login-submit'));
    await expect(page.locator(tid('err-login-email'))).toBeVisible();
    await expect(page.locator(tid('err-login-password'))).toHaveCount(0);
  });

  test('a wrong password is rejected by the server', async ({ page }) => {
    await page.goto('/');
    await page.fill(tid('login-email'), E2E_EMAIL);
    await page.fill(tid('login-password'), 'wrong-password');
    const [res] = await Promise.all([
      page.waitForResponse(r => r.url().endsWith('/api/auth/login')),
      page.click(tid('login-submit')),
    ]);
    expect(res.status()).toBe(401);
    await expect(page.locator(tid('login-error'))).toHaveText('אימייל או סיסמה שגויים');
    expect(await token(page)).toBeNull();
  });

  test('a valid login stores a JWT and opens the task list', async ({ page }) => {
    await login(page);
    const jwt = await token(page);
    expect(jwt).toMatch(/^[\w-]+\.[\w-]+\.[\w-]+$/);
    const claims = JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url').toString());
    expect(claims.email).toBe(E2E_EMAIL);
  });

  test('a forged token is refused by the API and the user is sent back to login', async ({ page }) => {
    await login(page);
    // valid shape and a future expiry, but not signed with the server's secret
    const payload = Buffer.from(JSON.stringify({ sub: '1', email: 'x@y.z', exp: 4102444800 })).toString('base64url');
    await page.evaluate(t => localStorage.setItem('tasker_jwt', t), `eyJhbGciOiJIUzI1NiJ9.${payload}.forged`);
    const [res] = await Promise.all([
      page.waitForResponse(r => r.url().endsWith('/api/tasks')),
      page.evaluate(() => refreshTasks()),
    ]);
    expect(res.status()).toBe(401);
    await expect(page.locator('#screen-login')).toBeVisible();
  });
});
