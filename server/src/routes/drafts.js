// Drafts created from e-mails with medium/low AI confidence (screen "טיוטות").
//   GET  /api/drafts               -> sp_get_drafts
//   POST /api/drafts/:id/approve   -> sp_approve_draft  (body: the final field values)
//   POST /api/drafts/:id/reject    -> sp_reject_draft
const express = require('express');
const { callProc, selectFn } = require('../db');
const { HttpError, asyncRoute } = require('../middleware/errors');
const { validateTask } = require('../validate');

const router = express.Router();
const FIELDS = ['subject', 'description', 'project_id', 'priority_id', 'owner', 'start_date', 'due_date'];

router.get('/', asyncRoute(async (req, res) => {
  const drafts = await selectFn('sp_get_drafts');
  res.json({ count: drafts.length, drafts });
}));

router.post('/:id/approve', asyncRoute(async (req, res) => {
  const b = req.body || {};
  const errors = validateTask(b, { partial: true });
  if (errors.length) throw new HttpError(400, 'Invalid task', errors);
  const finalValues = {};
  for (const f of FIELDS) if (b[f] !== undefined) finalValues[f] = b[f];

  const { p_accuracy: accuracy } = await callProc('sp_approve_draft', {
    p_task_id: [req.params.id, 'text'],
    p_final_values: [JSON.stringify(finalValues), 'jsonb'],
    p_approved_by: [req.user.email, 'text'],
    p_accuracy: [null, 'numeric'],
  });
  res.json({ task_id: req.params.id, status: 'approved', accuracy });
}));

router.post('/:id/reject', asyncRoute(async (req, res) => {
  await callProc('sp_reject_draft', {
    p_task_id: [req.params.id, 'text'],
    p_rejected_by: [req.user.email, 'text'],
  });
  res.json({ task_id: req.params.id, status: 'rejected' });
}));

module.exports = router;
