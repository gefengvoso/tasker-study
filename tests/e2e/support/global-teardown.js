const connect = require('./db');
const cleanup = require('./cleanup');
const { E2E_EMAIL } = require('./env');

module.exports = async () => {
  const db = connect();
  await db.connect();
  try {
    await cleanup(db);
    await db.query('DELETE FROM app_users WHERE lower(email) = lower($1)', [E2E_EMAIL]);
  } finally {
    await db.end();
  }
};
