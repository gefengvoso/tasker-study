// Builds the page under test into .site/:
//   index.html with supabase-js swapped for support/supabase-mock.js, fed with a
//   JSON snapshot of the test database, so every screen shows the same data the
//   API server reads. Run by playwright.config.js before the tests.
const fs = require('fs');
const path = require('path');
const pg = require('pg');

pg.types.setTypeParser(1082, v => v);                                   // date -> 'YYYY-MM-DD'
pg.types.setTypeParser(1700, v => (v === null ? null : Number(v)));     // numeric -> number

const ROOT = path.resolve(__dirname, '../../..');
const OUT = path.resolve(__dirname, '../.site');
const TABLES = ['Status', 'Priority', 'Customers', 'Projects', 'Involved_People', 'Involved_People_Projects',
  'Tasks', 'Subtasks', 'Updates', 'Task_Status_History', 'Email_Metadata', 'Prompt', 'PromptLogs',
  'API_Usage_Logs', 'Ignored_Emails', 'SavedViews', 'Report_Templates', 'holidays', 'day_status', 'time_reports'];
const SUPABASE_TAG = /<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/@supabase\/supabase-js@[^"]+"><\/script>/;

async function buildSite() {
  const client = new pg.Client({ connectionString: process.env.DATABASE_URL, ssl: process.env.DATABASE_SSL === 'false' ? false : { rejectUnauthorized: false } });
  await client.connect();
  const seed = {};
  try {
    for (const t of TABLES) {
      const { rows } = await client.query(`SELECT * FROM "${t}"`);
      seed[t] = rows;
    }
  } finally {
    await client.end();
  }

  let html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  if (!SUPABASE_TAG.test(html)) throw new Error('supabase-js <script> tag not found in index.html');
  const json = JSON.stringify(seed).replace(/<\//g, '<\\/');
  const mock = fs.readFileSync(path.join(__dirname, 'supabase-mock.js'), 'utf8');
  html = html.replace(SUPABASE_TAG, () => `<script type="application/json" id="seed-data">${json}</script>\n<script>${mock}</script>`);

  fs.rmSync(OUT, { recursive: true, force: true });
  fs.mkdirSync(OUT, { recursive: true });
  fs.writeFileSync(path.join(OUT, 'index.html'), html);
  fs.cpSync(path.join(ROOT, 'Docs'), path.join(OUT, 'Docs'), { recursive: true });
}

module.exports = buildSite;
if (require.main === module) buildSite().then(() => console.log('built', OUT), e => { console.error(e); process.exit(1); });
