// Before all tests: create the E2E user, then snapshot the database into the page.
const connect = require('./db');
const buildSite = require('./build-site');
const cleanup = require('./cleanup');
const { E2E_EMAIL, E2E_PASSWORD } = require('./env');

module.exports = async () => {
  const db = connect();
  await db.connect();
  try {
    await cleanup(db);
    await db.query('DELETE FROM app_users WHERE lower(email) = lower($1)', [E2E_EMAIL]);
    await db.query("CALL sp_create_app_user(NULL, $1, $2, 'E2E User', 'user')", [E2E_EMAIL, E2E_PASSWORD]);
  } finally {
    await db.end();
  }
  await buildSite();
};
