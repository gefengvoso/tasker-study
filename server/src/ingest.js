// E-mail intake pipeline (plan step 5): Gmail -> POST /api/ingest/email -> here.
//
//   1. sp_ingest_email        store the e-mail (skips duplicates and ignore rules)
//   2. sp_find_task_by_thread  is a task already following this thread?
//   3. sp_get_ai_context      projects, priorities, statuses, open tasks, prompt
//   4. AI classify (Gemini)   -> type + fields + confidence
//   5. act by type:
//        NEW_TASK       sp_create_task_draft (high -> open task, medium/low -> draft)
//        SUBTASK        sp_add_subtask
//        STATUS_UPDATE  sp_apply_status_update
//        COMMENT        sp_add_update
//        IGNORE         nothing
//      Medium/low confidence on SUBTASK / STATUS_UPDATE / COMMENT is not applied
//      to the existing task: it becomes a draft for review instead.
//   6. sp_log_api_usage + sp_log_prompt   token usage and the AI's answer
//
// Steps 1-6 run in ONE transaction: if anything fails (AI error, bad answer,
// a procedure rejects a value) nothing is stored, so the Gmail script's retry
// processes the e-mail again instead of seeing it as a duplicate. Token usage
// is logged outside the transaction, so a paid AI call is recorded either way.
const { callProc, selectFn, withTransaction } = require('./db');
const ai = require('./ai');
const { HttpError } = require('./middleware/errors');
const { PROMPT_VERSION, buildPrompt, parseJson, normalize } = require('./ai/prompt');

const ACTION = { NEW_TASK: 'task_created', SUBTASK: 'subtask_created', STATUS_UPDATE: 'status_updated', COMMENT: 'comment_added', IGNORE: 'ignored' };

async function ingestEmail(email) {
  let usage = null;
  try {
    return await withTransaction(db => processEmail(email, db, u => { usage = u; }));
  } finally {
    if (usage) await callProc('sp_log_api_usage', usage).catch(err => console.error('usage log failed', err));
  }
}

async function processEmail(email, db, setUsage) {
  // 1. Store
  const stored = await callProc('sp_ingest_email', {
    p_metadata_id: [null, 'int'],
    p_is_duplicate: [null, 'boolean'],
    p_is_ignored: [null, 'boolean'],
    p_message_id: [email.message_id, 'text'],
    p_thread_id: [email.thread_id || null, 'text'],
    p_sender: [email.from, 'text'],
    p_recipients: [email.to || null, 'text'],
    p_subject: [email.subject || null, 'text'],
    p_body: [email.body || null, 'text'],
    p_received_at: [email.received_at || null, 'timestamptz'],
  }, db);
  if (stored.p_is_duplicate) return { status: 'duplicate', metadata_id: stored.p_metadata_id };
  if (stored.p_is_ignored) return { status: 'ignored_by_rule' };
  const metadataId = stored.p_metadata_id;

  // 2-3. Context
  const [threadTask] = email.thread_id
    ? await selectFn('sp_find_task_by_thread', { p_thread_id: [email.thread_id, 'text'] }, db) : [];
  const { rows: [{ ctx: context }] } = await db.query('SELECT sp_get_ai_context() AS ctx');

  // 4. Classify (one retry if the answer is not valid JSON)
  const prompt = buildPrompt({ email, context, threadTask });
  let answer;
  let raw;
  let tokensIn = 0;
  let tokensOut = 0;
  for (let attempt = 1; attempt <= 2 && raw === undefined; attempt++) {
    answer = await ai.classify(prompt);
    tokensIn += answer.inputTokens;
    tokensOut += answer.outputTokens;
    setUsage({
      p_email_subject: [email.subject || '', 'text'],
      p_thread_id: [email.thread_id || null, 'text'],
      p_input_tokens: [tokensIn, 'int'],
      p_output_tokens: [tokensOut, 'int'],
      p_cost_usd: [0, 'numeric'],
      p_source_type: ['email', 'text'],
      p_is_ignored: [false, 'boolean'],
    });
    try {
      raw = parseJson(answer.text);
      if (!raw || typeof raw !== 'object' || Array.isArray(raw)) raw = Array.isArray(raw) && raw[0] && typeof raw[0] === 'object' ? raw[0] : undefined;
    } catch {
      raw = undefined;
    }
    if (raw === undefined) console.error(`AI answer #${attempt} is not a JSON object:`, String(answer.text).slice(0, 500));
  }
  if (raw === undefined) throw new HttpError(502, 'AI answer is not a valid JSON object');
  const r = normalize(raw, { context, threadTask });
  const sender = email.from;

  // 5. Act
  let type = r.type;
  let taskId = r.task_id;
  let subtaskId = null;
  const isDraft = type !== 'IGNORE' && r.confidence !== 'high';
  if (isDraft && type !== 'NEW_TASK') type = 'NEW_TASK';   // review before touching an existing task

  if (type === 'NEW_TASK') {
    ({ p_task_id: taskId } = await callProc('sp_create_task_draft', {
      p_task_id: [null, 'text'],
      p_metadata_id: [metadataId, 'int'],
      p_subject: [r.subject || email.subject || '(no subject)', 'text'],
      p_description: [r.description, 'text'],
      p_project_id: [r.project_id, 'int'],
      p_priority_id: [r.priority_id, 'int'],
      p_due_date: [r.due_date, 'date'],
      p_confidence: [r.confidence, 'text'],
      p_thread_id: [email.thread_id || null, 'text'],
      p_involved_people: [[email.from, email.to].filter(Boolean).join(', ') || null, 'text'],
    }, db));
  } else if (type === 'SUBTASK') {
    ({ p_subtask_id: subtaskId } = await callProc('sp_add_subtask', {
      p_subtask_id: [null, 'text'],
      p_task_id: [taskId, 'text'],
      p_subject: [r.subject || email.subject || '(no subject)', 'text'],
      p_description: [r.description, 'text'],
      p_priority_id: [r.priority_id, 'int'],
      p_due_date: [r.due_date, 'date'],
      p_source: ['email', 'text'],
      p_thread_id: [email.thread_id || null, 'text'],
    }, db));
  } else if (type === 'STATUS_UPDATE') {
    await callProc('sp_apply_status_update', {
      p_task_id: [taskId, 'text'],
      p_status_id: [r.status_id, 'int'],
      p_note: [r.description || r.subject || 'status update from e-mail', 'text'],
      p_updated_by: [sender, 'text'],
    }, db);
  } else if (type === 'COMMENT') {
    await callProc('sp_add_update', {
      p_update_id: [null, 'int'],
      p_task_id: [taskId, 'text'],
      p_description: [r.description || r.subject || email.subject, 'text'],
      p_type: ['COMMENT', 'text'],
      p_updated_by: [sender, 'text'],
    }, db);
  }

  // 6. Log the parse (approval_status stays empty until a draft is reviewed)
  const priorityName = (context.priorities || []).find(p => p.id === r.priority_id)?.name || null;
  await callProc('sp_log_prompt', {
    p_log_id: [null, 'int'],
    p_metadata_id: [metadataId, 'int'],
    p_task_id: [taskId, 'text'],
    p_subtask_id: [null, 'int'],
    p_classification: [r.type, 'text'],
    p_subject: [r.subject, 'text'],
    p_description: [r.description, 'text'],
    p_due_date: [r.due_date, 'date'],
    p_priority: [priorityName, 'text'],
    p_thread_id: [email.thread_id || null, 'text'],
    p_prompt_version: [PROMPT_VERSION, 'text'],
    p_ai_values: [JSON.stringify({ ...r, model: answer.model }), 'jsonb'],
  }, db);

  return {
    status: 'processed',
    metadata_id: metadataId,
    classification: r.type,
    confidence: r.confidence,
    action: isDraft ? 'draft_created' : ACTION[type],
    task_id: taskId,
    subtask_id: subtaskId,
    reason: r.reason,
  };
}

module.exports = { ingestEmail };
