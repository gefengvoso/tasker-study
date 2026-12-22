// The e-mail classification prompt. The base instructions live here (versioned
// as PROMPT_VERSION); the active row of the "Prompt" table is appended as extra
// instructions unless it is the study placeholder.
const PROMPT_VERSION = 'api-v1';

const TYPES = ['NEW_TASK', 'SUBTASK', 'STATUS_UPDATE', 'COMMENT', 'IGNORE'];
const CONFIDENCE = ['high', 'medium', 'low'];

const BASE = `You classify incoming business e-mails for a task manager.
Decide what the e-mail means for the task list and answer with ONE JSON object only.

Types:
- NEW_TASK: a new request or piece of work that is not an existing open task.
- SUBTASK: a new piece of work that belongs under an existing open task.
- STATUS_UPDATE: the e-mail says an existing task changed state (done, waiting, blocked, started...).
- COMMENT: information about an existing task that changes nothing (a question, an answer, a progress note).
- IGNORE: newsletters, automatic notifications, thanks-only replies, anything with no work in it.

Rules:
- Pick the existing task from "open_tasks" (match the thread first, then the subject and content).
  If a task already follows this thread ("thread_task"), prefer SUBTASK / STATUS_UPDATE / COMMENT on it.
- Use only ids that appear in the context (task_id, project_id, priority_id, status_id). Use null when unsure.
- subject: short, in the e-mail's language, at most 120 characters. description: 1-3 sentences summary.
- due_date: YYYY-MM-DD only when the e-mail states or clearly implies a date, else null.
- confidence: "high" only when the type and the target task/project are clear; "medium" if one is a guess; "low" otherwise.

JSON shape:
{"type": "NEW_TASK|SUBTASK|STATUS_UPDATE|COMMENT|IGNORE",
 "confidence": "high|medium|low",
 "task_id": "T-001 or null",
 "project_id": 1 or null,
 "priority_id": 1 or null,
 "status_id": 1 or null,
 "subject": "...",
 "description": "...",
 "due_date": "YYYY-MM-DD or null",
 "reason": "one short sentence on why"}`;

function buildPrompt({ email, context, threadTask }) {
  const extra = context?.prompt?.content && !/^PLACEHOLDER/i.test(context.prompt.content)
    ? `\n\nAdditional instructions:\n${context.prompt.content}` : '';
  const ctx = {
    today: new Date().toISOString().slice(0, 10),
    thread_task: threadTask || null,
    projects: context?.projects || [],
    priorities: context?.priorities || [],
    statuses: context?.statuses || [],
    open_tasks: (context?.open_tasks || []).slice(0, 150),
  };
  const mail = {
    from: email.from, to: email.to, subject: email.subject,
    received_at: email.received_at, body: String(email.body || '').slice(0, 8000),
  };
  return `${BASE}${extra}\n\nContext:\n${JSON.stringify(ctx)}\n\nE-mail:\n${JSON.stringify(mail)}`;
}

// Pulls the JSON object out of the model's text (it may wrap it in ```json fences).
function parseJson(text) {
  const s = String(text || '').trim().replace(/^```(?:json)?\s*/i, '').replace(/```$/, '').trim();
  try { return JSON.parse(s); } catch { /* fall through */ }
  const m = s.match(/\{[\s\S]*\}/);
  if (!m) throw new Error('AI answer is not JSON');
  return JSON.parse(m[0]);
}

// Keeps only valid values: unknown ids become null, and a type that needs a
// task without one falls back to NEW_TASK with low confidence.
function normalize(raw, { context, threadTask }) {
  const ids = key => new Set((context?.[key] || []).map(x => String(x.id)));
  const projects = ids('projects'), priorities = ids('priorities'), statuses = ids('statuses'), tasks = ids('open_tasks');
  if (threadTask?.task_id) tasks.add(threadTask.task_id);
  const intIn = (v, set) => (v !== null && v !== undefined && set.has(String(v)) ? Number(v) : null);

  const r = {
    type: TYPES.includes(raw.type) ? raw.type : 'NEW_TASK',
    confidence: CONFIDENCE.includes(raw.confidence) ? raw.confidence : 'low',
    task_id: raw.task_id && tasks.has(String(raw.task_id)) ? String(raw.task_id) : null,
    project_id: intIn(raw.project_id, projects),
    priority_id: intIn(raw.priority_id, priorities),
    status_id: intIn(raw.status_id, statuses),
    subject: String(raw.subject || '').trim().slice(0, 200),
    description: raw.description ? String(raw.description).trim() : null,
    due_date: /^\d{4}-\d{2}-\d{2}$/.test(raw.due_date || '') ? raw.due_date : null,
    reason: raw.reason ? String(raw.reason).slice(0, 500) : null,
  };
  if (!r.task_id && threadTask?.task_id && ['SUBTASK', 'STATUS_UPDATE', 'COMMENT'].includes(r.type)) r.task_id = threadTask.task_id;
  const needsTask = ['SUBTASK', 'STATUS_UPDATE', 'COMMENT'].includes(r.type);
  if ((needsTask && !r.task_id) || (r.type === 'STATUS_UPDATE' && !r.status_id)) {
    r.type = 'NEW_TASK';
    r.confidence = 'low';
  }
  return r;
}

module.exports = { PROMPT_VERSION, TYPES, buildPrompt, parseJson, normalize };
