// API integration tests (node:test + supertest) against a real Postgres that
// has supabase/01-07 loaded. They create and delete their own rows.
//
//   DATABASE_URL=postgres://... DATABASE_SSL=false JWT_SECRET=test npm test
//
// Never point DATABASE_URL at the shared Supabase project when running tests.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret';
const request = require('supertest');
const jwt = require('jsonwebtoken');
const app = require('../src/app');
const { pool } = require('../src/db');

const EMAIL = 'api.test@studydemo.example';
const PASSWORD = 'test-password-123';
let token;
let auth;

before(async () => {
  await pool.query("CALL sp_create_app_user(NULL, $1, $2, 'API Test', 'user')", [EMAIL, PASSWORD]);
});

after(async () => {
  await pool.query('DELETE FROM app_users WHERE lower(email) = lower($1)', [EMAIL]);
  await pool.end();
});

test('GET /api/health is public', async () => {
  const res = await request(app).get('/api/health').expect(200);
  assert.equal(res.body.db, 'ok');
});

test('protected routes return 401 without a token', async () => {
  await request(app).get('/api/tasks').expect(401);
  await request(app).post('/api/tasks').send({ subject: 'x' }).expect(401);
  await request(app).get('/api/reports/hours').expect(401);
});

test('protected routes return 401 with a bad or expired token', async () => {
  await request(app).get('/api/tasks').set('Authorization', 'Bearer not.a.jwt').expect(401);
  const forged = jwt.sign({ sub: '1', email: EMAIL }, 'some-other-secret');
  await request(app).get('/api/tasks').set('Authorization', `Bearer ${forged}`).expect(401);
  const expired = jwt.sign({ sub: '1', email: EMAIL }, process.env.JWT_SECRET, { expiresIn: -10 });
  const res = await request(app).get('/api/tasks').set('Authorization', `Bearer ${expired}`).expect(401);
  assert.equal(res.body.error, 'Token expired');
});

test('login validates input and rejects wrong credentials', async () => {
  const bad = await request(app).post('/api/auth/login').send({ email: 'not-an-email' }).expect(400);
  assert.ok(bad.body.details.some(d => d.field === 'email'));
  assert.ok(bad.body.details.some(d => d.field === 'password'));
  await request(app).post('/api/auth/login').send({ email: EMAIL, password: 'wrong-password' }).expect(401);
  await request(app).post('/api/auth/login').send({ email: 'nobody@studydemo.example', password: 'x' }).expect(401);
});

test('login returns a JWT with the user claims', async () => {
  const res = await request(app).post('/api/auth/login')
    .send({ email: EMAIL.toUpperCase(), password: PASSWORD }).expect(200);
  token = res.body.token;
  auth = { Authorization: `Bearer ${token}` };
  const claims = jwt.verify(token, process.env.JWT_SECRET);
  assert.equal(claims.email, EMAIL);
  assert.equal(claims.role, 'user');
  assert.ok(claims.exp > claims.iat);
  const me = await request(app).get('/api/auth/me').set(auth).expect(200);
  assert.equal(me.body.user.email, EMAIL);
});

test('GET /api/tasks lists and filters tasks', async () => {
  const all = await request(app).get('/api/tasks').set(auth).expect(200);
  assert.ok(all.body.count > 0);
  assert.ok(all.body.tasks.every(t => t.status_classification !== 'draft'));
  const p1 = await request(app).get('/api/tasks?project=1').set(auth).expect(200);
  assert.ok(p1.body.tasks.every(t => t.project_id === 1));
  const drafts = await request(app).get('/api/tasks?include_drafts=true').set(auth).expect(200);
  assert.ok(drafts.body.count >= all.body.count);
  await request(app).get('/api/tasks?project=abc').set(auth).expect(400);
});

test('task CRUD: create, read, update, change status, delete', async () => {
  // validation
  const invalid = await request(app).post('/api/tasks').set(auth)
    .send({ subject: '  ', start_date: '2026-12-10', due_date: '2026-12-01' }).expect(400);
  assert.deepEqual(invalid.body.details.map(d => d.field).sort(), ['due_date', 'subject']);
  await request(app).post('/api/tasks').set(auth).send({ subject: 'x', project_id: 99999 }).expect(400);

  // create
  const created = await request(app).post('/api/tasks').set(auth)
    .send({ subject: 'API test task', project_id: 1, priority_id: 2, due_date: '2027-01-31', estimated_hours: 5 })
    .expect(201);
  const id = created.body.task_id;
  assert.match(id, /^T-\d{3,}$/);
  assert.equal(created.headers.location, `/api/tasks/${id}`);
  assert.equal(created.body.status_classification, 'open');
  assert.equal(created.body.estimated_hours, 5);

  // read
  const read = await request(app).get(`/api/tasks/${id}`).set(auth).expect(200);
  assert.equal(read.body.subject, 'API test task');

  // update (partial body keeps the other fields)
  const updated = await request(app).put(`/api/tasks/${id}`).set(auth)
    .send({ subject: 'API test task (edited)', priority_id: 1 }).expect(200);
  assert.equal(updated.body.subject, 'API test task (edited)');
  assert.equal(updated.body.priority_id, 1);
  assert.equal(updated.body.project_id, 1);
  assert.equal(updated.body.due_date, '2027-01-31');

  // status
  const statuses = await pool.query(`SELECT "ID" FROM "Status" WHERE "Classification" = 'closed' ORDER BY "Ranking" DESC LIMIT 1`);
  const done = await request(app).patch(`/api/tasks/${id}/status`).set(auth)
    .send({ status_id: statuses.rows[0].ID, note: 'finished in test' }).expect(200);
  assert.equal(done.body.status_classification, 'closed');
  assert.ok(done.body.completed_at);
  const log = await pool.query(`SELECT "Updated_By" FROM "Updates" WHERE "Task_ID" = $1 AND type = 'status_change'`, [id]);
  assert.equal(log.rows[0].Updated_By, EMAIL);
  await request(app).patch(`/api/tasks/${id}/status`).set(auth).send({}).expect(400);

  // delete
  await request(app).delete(`/api/tasks/${id}`).set(auth).expect(204);
  await request(app).get(`/api/tasks/${id}`).set(auth).expect(404);
  await request(app).delete(`/api/tasks/${id}`).set(auth).expect(404);
  await request(app).put(`/api/tasks/${id}`).set(auth).send({ subject: 'gone' }).expect(404);
});

test('time report + hours summary', async () => {
  const task = await request(app).post('/api/tasks').set(auth).send({ subject: 'API hours task', project_id: 2 }).expect(201);
  const id = task.body.task_id;
  try {
    const bad = await request(app).post('/api/time-reports').set(auth)
      .send({ date: '2027-02-01', start_time: '09:00', end_time: '09:05', task_id: id }).expect(400);
    assert.equal(bad.body.details[0].field, 'end_time');
    await request(app).post('/api/time-reports').set(auth)
      .send({ date: '2027-02-01', start_time: '9:00', end_time: '10:00' }).expect(400);

    const ok = await request(app).post('/api/time-reports').set(auth)
      .send({ date: '2027-02-01', start_time: '09:00', end_time: '11:30', task_id: id, description: 'test work' })
      .expect(201);
    assert.ok(ok.body.id > 0);

    const sum = await request(app).get('/api/reports/hours?from=2027-02-01&to=2027-02-28&project=2').set(auth).expect(200);
    assert.equal(sum.body.rows.length, 1);
    assert.equal(sum.body.rows[0].month_label, '2027-02');
    assert.equal(sum.body.total_hours, 2.5);
    await request(app).get('/api/reports/hours?from=yesterday').set(auth).expect(400);

    const after = await request(app).get(`/api/tasks/${id}`).set(auth).expect(200);
    assert.equal(after.body.reported_hours, 2.5);
  } finally {
    await request(app).delete(`/api/tasks/${id}`).set(auth).expect(204); // cascades the time report
  }
});

test('unknown route returns 404 and broken JSON returns 400', async () => {
  await request(app).get('/api/nope').expect(404);
  await request(app).post('/api/auth/login').set('Content-Type', 'application/json').send('{bad json').expect(400);
});
