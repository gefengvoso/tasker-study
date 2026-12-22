// Server-side validation (the same rules the browser forms check, and the
// Stored Procedures check again). Each validator returns a list of
// { field, message }; an empty list means the input is valid.
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const TIME_RE = /^([01]\d|2[0-3]):[0-5]\d$/;
const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

const isBlank = v => v === undefined || v === null || v === '';
const isDate = v => DATE_RE.test(v) && !Number.isNaN(Date.parse(`${v}T00:00:00Z`));
const isPosInt = v => Number.isInteger(Number(v)) && Number(v) > 0;

function validateLogin(body) {
  const errors = [];
  if (isBlank(body.email) || !EMAIL_RE.test(body.email)) errors.push({ field: 'email', message: 'A valid e-mail is required' });
  if (isBlank(body.password)) errors.push({ field: 'password', message: 'Password is required' });
  return errors;
}

// partial = true for PUT, where missing fields keep their current value.
function validateTask(body, { partial = false } = {}) {
  const errors = [];
  if (!partial || body.subject !== undefined) {
    if (isBlank(body.subject) || String(body.subject).trim() === '') errors.push({ field: 'subject', message: 'Subject is required' });
    else if (String(body.subject).length > 200) errors.push({ field: 'subject', message: 'Subject is longer than 200 characters' });
  }
  for (const f of ['project_id', 'status_id', 'priority_id']) {
    if (!isBlank(body[f]) && !isPosInt(body[f])) errors.push({ field: f, message: `${f} must be a positive integer` });
  }
  for (const f of ['start_date', 'due_date']) {
    if (!isBlank(body[f]) && !isDate(body[f])) errors.push({ field: f, message: `${f} must be YYYY-MM-DD` });
  }
  if (isDate(body.start_date) && isDate(body.due_date) && body.due_date < body.start_date) {
    errors.push({ field: 'due_date', message: 'Due date is before start date' });
  }
  if (!isBlank(body.estimated_hours)) {
    const h = Number(body.estimated_hours);
    if (Number.isNaN(h) || h < 0 || h > 1000) errors.push({ field: 'estimated_hours', message: 'estimated_hours must be between 0 and 1000' });
  }
  if (!isBlank(body.owner) && String(body.owner).length > 200) errors.push({ field: 'owner', message: 'Owner is too long' });
  return errors;
}

function validateStatus(body) {
  return isPosInt(body.status_id) ? [] : [{ field: 'status_id', message: 'status_id is required (positive integer)' }];
}

function minutes(t) { const [h, m] = t.split(':').map(Number); return h * 60 + m; }

function validateTimeReport(body) {
  const errors = [];
  if (!isDate(body.date)) errors.push({ field: 'date', message: 'date is required (YYYY-MM-DD)' });
  if (!TIME_RE.test(body.start_time || '')) errors.push({ field: 'start_time', message: 'start_time is required (HH:MM)' });
  if (!TIME_RE.test(body.end_time || '')) errors.push({ field: 'end_time', message: 'end_time is required (HH:MM)' });
  if (!isBlank(body.end_date) && !isDate(body.end_date)) errors.push({ field: 'end_date', message: 'end_date must be YYYY-MM-DD' });
  if (isBlank(body.task_id) && isBlank(body.subtask_id)) errors.push({ field: 'task_id', message: 'task_id or subtask_id is required' });
  if (!errors.length) {
    const days = isBlank(body.end_date) ? 0 : (Date.parse(body.end_date) - Date.parse(body.date)) / 86400000;
    const hours = (days * 1440 + minutes(body.end_time) - minutes(body.start_time)) / 60;
    if (hours < 0.25 || hours > 24) errors.push({ field: 'end_time', message: 'Duration must be between 0.25 and 24 hours' });
  }
  if (!isBlank(body.description) && String(body.description).length > 1000) errors.push({ field: 'description', message: 'Description is too long' });
  return errors;
}

// E-mail sent by the Gmail Apps Script to POST /api/ingest/email
function validateEmail(body) {
  const errors = [];
  if (isBlank(body.message_id)) errors.push({ field: 'message_id', message: 'message_id is required' });
  if (isBlank(body.from)) errors.push({ field: 'from', message: 'from is required' });
  if (isBlank(body.subject) && isBlank(body.body)) errors.push({ field: 'body', message: 'subject or body is required' });
  if (!isBlank(body.received_at) && Number.isNaN(Date.parse(body.received_at))) {
    errors.push({ field: 'received_at', message: 'received_at must be an ISO date-time' });
  }
  if (!isBlank(body.body) && String(body.body).length > 200000) errors.push({ field: 'body', message: 'body is too long' });
  return errors;
}

module.exports = { validateEmail, validateLogin, validateTask, validateStatus, validateTimeReport, isDate, isPosInt };
