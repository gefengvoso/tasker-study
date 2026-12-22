// E-mail intake tests: POST /api/ingest/email with a fake AI provider (no real
// Gemini call), plus draft approve / reject. Same database rules as api.test.js.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret';
process.env.INGEST_API_KEY = 'test-ingest-key';
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/db');
const ai = require('../src/ai');

const EMAIL = 'ingest.test@studydemo.example';
const PASSWORD = 'test-password-123';
const RUN = `test-${Date.now()}`;
const KEY = { 'X-Ingest-Key': 'test-ingest-key' };
let auth;
let projectId;
let openTaskId;
const created = [];

// The fake provider answers with whatever the test puts in `nextAnswer`.
let nextAnswer;
let lastPrompt;
ai.setProvider(async prompt => {
  lastPrompt = prompt;
  return { text: JSON.stringify(nextAnswer), inputTokens: 1200, outputTokens: 80, model: 'fake' };
});

const mail = (n, extra = {}) => ({
  message_id: `<${RUN}-${n}@studydemo.example>`,
  thread_id: `${RUN}-thread-${n}`,
  from: 'client@studydemo.example',
  to: 'team@studydemo.example',
  subject: `Test mail ${n}`,
  body: 'Please prepare the quarterly report by Friday.',
  received_at: new Date().toISOString(),
  ...extra,
});

before(async () => {
  await pool.query("CALL sp_create_app_user(NULL, $1, $2, 'Ingest Test', 'user')", [EMAIL, PASSWORD]);
  const login = await request(app).post('/api/auth/login').send({ email: EMAIL, password: PASSWORD }).expect(200);
  auth = { Authorization: `Bearer ${login.body.token}` };
  ({ rows: [{ id: projectId }] } = await pool.query(`SELECT "ID" AS id FROM "Projects" WHERE "Status" = 'active' ORDER BY "ID" LIMIT 1`));
  const t = await request(app).post('/api/tasks').set(auth).send({ subject: `${RUN} open task`, project_id: projectId }).expect(201);
  openTaskId = t.body.task_id;
  created.push(openTaskId);
});

after(async () => {
  await pool.query(`DELETE FROM "Subtasks" WHERE "Task_ID" = ANY($1)`, [created]);
  await pool.query(`DELETE FROM "Tasks" WHERE "ID" = ANY($1)`, [created]);
  await pool.query(`DELETE FROM "Email_Metadata" WHERE "Message_ID" LIKE $1`, [`<${RUN}-%`]);
  await pool.query('DELETE FROM app_users WHERE lower(email) = lower($1)', [EMAIL]);
  await pool.end();
});

test('ingest needs the X-Ingest-Key header', async () => {
  await request(app).post('/api/ingest/email').send(mail(0)).expect(401);
  await request(app).post('/api/ingest/email').set('X-Ingest-Key', 'wrong').send(mail(0)).expect(401);
  // a user JWT is not enough either
  await request(app).post('/api/ingest/email').set(auth).send(mail(0)).expect(401);
});

test('ingest validates the e-mail', async () => {
  const res = await request(app).post('/api/ingest/email').set(KEY).send({ subject: 'x' }).expect(400);
  assert.ok(res.body.details.some(d => d.field === 'message_id'));
  assert.ok(res.body.details.some(d => d.field === 'from'));
});

test('high-confidence NEW_TASK opens a task right away; a repeat is a duplicate', async () => {
  nextAnswer = { type: 'NEW_TASK', confidence: 'high', project_id: projectId, subject: `${RUN} quarterly report`, description: 'Prepare the report', due_date: '2027-01-15' };
  const res = await request(app).post('/api/ingest/email').set(KEY).send(mail(1)).expect(201);
  assert.equal(res.body.action, 'task_created');
  created.push(res.body.task_id);
  assert.match(lastPrompt, /quarterly report by Friday/);

  const task = await request(app).get(`/api/tasks/${res.body.task_id}`).set(auth).expect(200);
  assert.equal(task.body.status_classification, 'open');
  assert.equal(task.body.source, 'email');
  assert.equal(task.body.due_date, '2027-01-15');

  const again = await request(app).post('/api/ingest/email').set(KEY).send(mail(1)).expect(200);
  assert.equal(again.body.status, 'duplicate');

  const { rows } = await pool.query(`SELECT "Classification", "Parser_Prompt_Version" FROM "PromptLogs" WHERE "Task_ID" = $1`, [res.body.task_id]);
  assert.equal(rows[0].Classification, 'NEW_TASK');
  assert.equal(rows[0].Parser_Prompt_Version, 'api-v1');
});

test('COMMENT on a known task adds an update; unknown ids from the AI are dropped', async () => {
  nextAnswer = { type: 'COMMENT', confidence: 'high', task_id: openTaskId, project_id: 99999, description: `${RUN} client confirmed` };
  const res = await request(app).post('/api/ingest/email').set(KEY).send(mail(2)).expect(201);
  assert.equal(res.body.action, 'comment_added');
  assert.equal(res.body.task_id, openTaskId);
  const { rows } = await pool.query(`SELECT 1 FROM "Updates" WHERE "Task_ID" = $1 AND "Description" = $2`, [openTaskId, `${RUN} client confirmed`]);
  assert.equal(rows.length, 1);
});

test('SUBTASK with high confidence goes under the task', async () => {
  nextAnswer = { type: 'SUBTASK', confidence: 'high', task_id: openTaskId, subject: `${RUN} sub item` };
  const res = await request(app).post('/api/ingest/email').set(KEY).send(mail(3)).expect(201);
  assert.equal(res.body.action, 'subtask_created');
  assert.match(res.body.subtask_id, /^T-\d+$/);
});

test('a task id the AI made up turns the answer into a low-confidence draft', async () => {
  nextAnswer = { type: 'STATUS_UPDATE', confidence: 'high', task_id: 'T-999999', status_id: 1, subject: `${RUN} made up` };
  const res = await request(app).post('/api/ingest/email').set(KEY).send(mail(4)).expect(201);
  assert.equal(res.body.classification, 'NEW_TASK');
  assert.equal(res.body.confidence, 'low');
  assert.equal(res.body.action, 'draft_created');
  created.push(res.body.task_id);
});

test('low-confidence drafts are listed, approved with accuracy, or rejected', async () => {
  nextAnswer = { type: 'NEW_TASK', confidence: 'medium', project_id: projectId, subject: `${RUN} draft A` };
  const a = await request(app).post('/api/ingest/email').set(KEY).send(mail(5)).expect(201);
  nextAnswer = { type: 'NEW_TASK', confidence: 'low', subject: `${RUN} draft B` };
  const b = await request(app).post('/api/ingest/email').set(KEY).send(mail(6)).expect(201);
  created.push(a.body.task_id, b.body.task_id);
  assert.equal(a.body.action, 'draft_created');

  const list = await request(app).get('/api/drafts').set(auth).expect(200);
  const ids = list.body.drafts.map(d => d.task_id);
  assert.ok(ids.includes(a.body.task_id) && ids.includes(b.body.task_id));
  await request(app).get('/api/drafts').expect(401);

  // change 1 of the 5 scored fields -> accuracy 0.8
  const ok = await request(app).post(`/api/drafts/${a.body.task_id}/approve`).set(auth)
    .send({ subject: `${RUN} draft A (fixed)` }).expect(200);
  assert.equal(ok.body.accuracy, 0.8);
  const approved = await request(app).get(`/api/tasks/${a.body.task_id}`).set(auth).expect(200);
  assert.equal(approved.body.status_classification, 'open');
  await request(app).post(`/api/drafts/${a.body.task_id}/approve`).set(auth).send({}).expect(400);

  await request(app).post(`/api/drafts/${b.body.task_id}/reject`).set(auth).expect(200);
  await request(app).get(`/api/tasks/${b.body.task_id}`).set(auth).expect(404);
  await request(app).post('/api/drafts/T-999999/reject').set(auth).expect(404);
});

test('a failure after storing rolls back, so the retry is processed (not a duplicate)', async () => {
  const realAnswer = { type: 'NEW_TASK', confidence: 'medium', project_id: projectId, subject: `${RUN} retry me` };
  let calls = 0;
  ai.setProvider(async () => { calls++; throw Object.assign(new Error('AI down'), { status: 502 }); });
  await request(app).post('/api/ingest/email').set(KEY).send(mail(7)).expect(500);
  const { rows } = await pool.query(`SELECT 1 FROM "Email_Metadata" WHERE "Message_ID" = $1`, [mail(7).message_id]);
  assert.equal(rows.length, 0, 'nothing stored after a failure');

  // the model answers with text that is not JSON once, then with JSON
  const answers = ['Sorry, I cannot help with that.', JSON.stringify(realAnswer)];
  ai.setProvider(async () => { calls++; return { text: answers.shift(), inputTokens: 10, outputTokens: 5, model: 'fake' }; });
  const res = await request(app).post('/api/ingest/email').set(KEY).send(mail(7)).expect(201);
  assert.equal(res.body.action, 'draft_created');
  created.push(res.body.task_id);
  assert.equal(calls, 3);

  // two non-JSON answers -> 502, still nothing stored
  ai.setProvider(async () => ({ text: 'not json', inputTokens: 1, outputTokens: 1, model: 'fake' }));
  await request(app).post('/api/ingest/email').set(KEY).send(mail(8)).expect(502);
  const again = await pool.query(`SELECT 1 FROM "Email_Metadata" WHERE "Message_ID" = $1`, [mail(8).message_id]);
  assert.equal(again.rows.length, 0);
});
