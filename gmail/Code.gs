/**
 * Tasker e-mail intake: Gmail -> Tasker API (plan step 5).
 *
 * Every few minutes this script sends new inbox e-mails to
 *   POST {API_URL}/api/ingest/email   (header X-Ingest-Key)
 * where the server classifies them with Gemini and creates a task, subtask,
 * status update or comment through the Stored Procedures.
 *
 * Setup (script.google.com, signed in with the Gmail account to read):
 *   1. New project -> paste this file.
 *   2. Project Settings -> Script properties:
 *        API_URL         https://tasker-api-742o.onrender.com
 *        INGEST_API_KEY  the same value as INGEST_API_KEY on Render
 *   3. Run `setup` once and approve the Gmail permission. It adds a trigger
 *      that runs `processNewEmails` every 5 minutes.
 *   Run `processNewEmails` by hand to test; see View -> Executions for the log.
 *
 * The server also ignores duplicates (same Message-ID), so running twice is safe.
 */

// Mails from the last LOOKBACK days in the inbox. Each Gmail message id that went
// through is remembered (script property PROCESSED_IDS), so nothing is sent twice
// and a mail that reaches the inbox late (e.g. moved out of Spam) is still picked up.
const SEARCH = 'in:inbox -in:chats -category:promotions -category:social';
const LOOKBACK = '2d';
const MAX_THREADS = 30;        // per run
const KEEP_IDS = 400;          // remembered message ids (fits the 9 KB property limit)

function setup() {
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'processNewEmails')
    .forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('processNewEmails').timeBased().everyMinutes(5).create();
  Logger.log('Trigger created: processNewEmails every 5 minutes');
}

function processNewEmails() {
  const props = PropertiesService.getScriptProperties();
  const apiUrl = (props.getProperty('API_URL') || '').replace(/\/$/, '');
  const key = props.getProperty('INGEST_API_KEY');
  if (!apiUrl || !key) throw new Error('Set API_URL and INGEST_API_KEY in Script properties');

  const lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) return;   // a previous run is still working
  try {
    const done = JSON.parse(props.getProperty('PROCESSED_IDS') || '[]');
    const doneSet = new Set(done);
    const me = Session.getEffectiveUser().getEmail().toLowerCase();
    const threads = GmailApp.search(`${SEARCH} newer_than:${LOOKBACK}`, 0, MAX_THREADS);

    const todo = [];
    threads.forEach(thread => thread.getMessages().forEach(m => {
      if (doneSet.has(m.getId())) return;
      if (me && m.getFrom().toLowerCase().includes(me)) return;   // skip mails I sent
      if (m.isInTrash()) return;
      todo.push({ thread, m });
    }));
    Logger.log(`${threads.length} threads checked, ${todo.length} new messages`);
    if (!todo.length) return;

    // Wake the free Render instance before the first real call (it sleeps when idle).
    UrlFetchApp.fetch(`${apiUrl}/api/health`, { muteHttpExceptions: true });

    let sent = 0, failed = 0;
    todo.forEach(({ thread, m }) => {
      const payload = {
        message_id: m.getHeader('Message-ID') || m.getId(),
        thread_id: thread.getId(),
        from: m.getFrom(),
        to: [m.getTo(), m.getCc()].filter(String).join(', '),
        subject: m.getSubject(),
        body: m.getPlainBody().slice(0, 20000),
        received_at: m.getDate().toISOString(),
      };
      const res = UrlFetchApp.fetch(`${apiUrl}/api/ingest/email`, {
        method: 'post',
        contentType: 'application/json',
        headers: { 'X-Ingest-Key': key },
        payload: JSON.stringify(payload),
        muteHttpExceptions: true,
      });
      const code = res.getResponseCode();
      if (code >= 200 && code < 300) {
        sent++;
        done.push(m.getId());
        Logger.log(`${code} ${payload.subject} -> ${res.getContentText()}`);
      } else {
        failed++;   // not remembered, so the next run retries it
        Logger.log(`FAILED ${code} ${payload.subject}: ${res.getContentText()}`);
      }
    });

    props.setProperty('PROCESSED_IDS', JSON.stringify(done.slice(-KEEP_IDS)));
    Logger.log(`Done: ${sent} sent, ${failed} failed`);
  } finally {
    lock.releaseLock();
  }
}
