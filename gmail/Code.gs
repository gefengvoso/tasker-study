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
 * The server ignores duplicates (same Message-ID), so running twice is safe.
 */

const SEARCH = 'in:inbox -in:chats -category:promotions -category:social';
const MAX_THREADS = 20;          // per run
const FIRST_RUN_LOOKBACK_H = 24; // on the very first run, look back this far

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
    const last = Number(props.getProperty('LAST_RUN_MS')) || Date.now() - FIRST_RUN_LOOKBACK_H * 3600 * 1000;
    const startedAt = Date.now();
    const afterSec = Math.floor(last / 1000) - 60;   // 1 minute overlap; the server drops duplicates
    const threads = GmailApp.search(`${SEARCH} after:${afterSec}`, 0, MAX_THREADS);

    // Wake the free Render instance before the first real call (it sleeps when idle).
    UrlFetchApp.fetch(`${apiUrl}/api/health`, { muteHttpExceptions: true });

    let sent = 0, failed = 0;
    const me = Session.getActiveUser().getEmail().toLowerCase();
    threads.forEach(thread => {
      thread.getMessages()
        .filter(m => m.getDate().getTime() > last - 60000)
        .filter(m => !m.getFrom().toLowerCase().includes(me))   // skip mails I sent
        .forEach(m => {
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
            Logger.log(`${code} ${payload.subject} -> ${res.getContentText()}`);
          } else {
            failed++;
            Logger.log(`FAILED ${code} ${payload.subject}: ${res.getContentText()}`);
          }
        });
    });

    // Move the bookmark forward only when every message went through, so failures are retried.
    if (!failed) props.setProperty('LAST_RUN_MS', String(startedAt));
    Logger.log(`Done: ${sent} sent, ${failed} failed, ${threads.length} threads checked`);
  } finally {
    lock.releaseLock();
  }
}
