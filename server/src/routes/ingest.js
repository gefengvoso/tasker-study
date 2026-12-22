// POST /api/ingest/email: called by the Gmail Apps Script (gmail/Code.gs) for
// each new e-mail. Protected by the shared secret INGEST_API_KEY sent in the
// X-Ingest-Key header (a machine caller, so no user JWT).
const crypto = require('crypto');
const express = require('express');
const config = require('../config');
const { HttpError, asyncRoute } = require('../middleware/errors');
const { validateEmail } = require('../validate');
const { ingestEmail } = require('../ingest');

const router = express.Router();

function requireIngestKey(req, res, next) {
  if (!config.ingestApiKey) return next(new HttpError(503, 'E-mail intake is not configured (INGEST_API_KEY)'));
  const sent = Buffer.from(String(req.get('X-Ingest-Key') || ''));
  const want = Buffer.from(config.ingestApiKey);
  if (sent.length !== want.length || !crypto.timingSafeEqual(sent, want)) {
    return next(new HttpError(401, 'Invalid ingest key'));
  }
  return next();
}

router.post('/email', requireIngestKey, asyncRoute(async (req, res) => {
  const b = req.body || {};
  const errors = validateEmail(b);
  if (errors.length) throw new HttpError(400, 'Invalid e-mail', errors);
  const result = await ingestEmail({
    message_id: String(b.message_id),
    thread_id: b.thread_id ? String(b.thread_id) : null,
    from: String(b.from),
    to: b.to ? String(b.to) : null,
    subject: b.subject ? String(b.subject) : '',
    body: b.body ? String(b.body) : '',
    received_at: b.received_at || null,
  });
  res.status(result.status === 'processed' ? 201 : 200).json(result);
}));

module.exports = router;
