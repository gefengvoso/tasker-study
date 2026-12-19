// Tasks: the REST entity with full CRUD (requirement 4). All routes are protected.
//   GET    /api/tasks              list with filters  -> sp_get_tasks
//   GET    /api/tasks/:id          one task           -> sp_get_task_by_id
//   POST   /api/tasks              create             -> sp_create_task
//   PUT    /api/tasks/:id          update             -> sp_update_task
//   PATCH  /api/tasks/:id/status   change status      -> sp_apply_status_update
//   DELETE /api/tasks/:id          delete             -> sp_delete_task
const express = require('express');
const { callProc, selectFn } = require('../db');
const { HttpError, asyncRoute } = require('../middleware/errors');
const { validateTask, validateStatus, isPosInt } = require('../validate');

const router = express.Router();

const orNull = v => (v === undefined || v === '' ? null : v);
const intOrNull = v => (v === undefined || v === null || v === '' ? null : Number(v));
const bool = v => v === true || v === 'true' || v === '1';

async function findTask(id) {
  const [task] = await selectFn('sp_get_task_by_id', { p_task_id: [id, 'text'] });
  if (!task) throw new HttpError(404, `task ${id} not found`);
  return task;
}

router.get('/', asyncRoute(async (req, res) => {
  const q = req.query;
  for (const f of ['customer', 'project', 'status', 'priority']) {
    if (q[f] !== undefined && q[f] !== '' && !isPosInt(q[f])) throw new HttpError(400, `${f} must be a positive integer`);
  }
  const tasks = await selectFn('sp_get_tasks', {
    p_customer_id: [intOrNull(q.customer), 'int'],
    p_project_id: [intOrNull(q.project), 'int'],
    p_status_id: [intOrNull(q.status), 'int'],
    p_priority_id: [intOrNull(q.priority), 'int'],
    p_owner: [orNull(q.owner), 'text'],
    p_search: [orNull(q.q), 'text'],
    p_include_drafts: [bool(q.include_drafts), 'boolean'],
    p_include_closed: [q.include_closed === undefined ? true : bool(q.include_closed), 'boolean'],
  });
  res.json({ count: tasks.length, tasks });
}));

router.get('/:id', asyncRoute(async (req, res) => {
  res.json(await findTask(req.params.id));
}));

router.post('/', asyncRoute(async (req, res) => {
  const b = req.body || {};
  const errors = validateTask(b);
  if (errors.length) throw new HttpError(400, 'Invalid task', errors);

  const { p_task_id: id } = await callProc('sp_create_task', {
    p_task_id: [null, 'text'],
    p_subject: [String(b.subject).trim(), 'text'],
    p_description: [orNull(b.description), 'text'],
    p_project_id: [intOrNull(b.project_id), 'int'],
    p_status_id: [intOrNull(b.status_id), 'int'],
    p_priority_id: [intOrNull(b.priority_id), 'int'],
    p_owner: [orNull(b.owner), 'text'],
    p_start_date: [orNull(b.start_date), 'date'],
    p_due_date: [orNull(b.due_date), 'date'],
    p_estimated_hours: [intOrNull(b.estimated_hours), 'numeric'],
    p_source: ['manual', 'text'],
  });
  res.status(201).location(`/api/tasks/${id}`).json(await findTask(id));
}));

// Fields missing from the body keep their current value; send null to clear one.
router.put('/:id', asyncRoute(async (req, res) => {
  const b = req.body || {};
  const errors = validateTask(b, { partial: true });
  if (errors.length) throw new HttpError(400, 'Invalid task', errors);

  const cur = await findTask(req.params.id);
  const pick = (field, current) => (b[field] === undefined ? current : b[field]);

  await callProc('sp_update_task', {
    p_task_id: [req.params.id, 'text'],
    p_subject: [String(pick('subject', cur.subject)).trim(), 'text'],
    p_description: [orNull(pick('description', cur.description)), 'text'],
    p_project_id: [intOrNull(pick('project_id', cur.project_id)), 'int'],
    p_status_id: [intOrNull(pick('status_id', cur.status_id)), 'int'],
    p_priority_id: [intOrNull(pick('priority_id', cur.priority_id)), 'int'],
    p_owner: [orNull(pick('owner', cur.owner)), 'text'],
    p_start_date: [orNull(pick('start_date', cur.start_date)), 'date'],
    p_due_date: [orNull(pick('due_date', cur.due_date)), 'date'],
    p_estimated_hours: [intOrNull(pick('estimated_hours', cur.estimated_hours)), 'numeric'],
    p_updated_by: [req.user.email, 'text'],
  });
  res.json(await findTask(req.params.id));
}));

router.patch('/:id/status', asyncRoute(async (req, res) => {
  const b = req.body || {};
  const errors = validateStatus(b);
  if (errors.length) throw new HttpError(400, 'Invalid status change', errors);

  await callProc('sp_apply_status_update', {
    p_task_id: [req.params.id, 'text'],
    p_status_id: [Number(b.status_id), 'int'],
    p_note: [orNull(b.note), 'text'],
    p_updated_by: [req.user.email, 'text'],
  });
  res.json(await findTask(req.params.id));
}));

router.delete('/:id', asyncRoute(async (req, res) => {
  await callProc('sp_delete_task', { p_task_id: [req.params.id, 'text'] });
  res.status(204).end();
}));

module.exports = router;
