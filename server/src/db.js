// Database access. The API never touches tables directly: every route runs
// a Stored Procedure (CALL sp_...) or a query function (SELECT * FROM sp_get_...).
const pg = require('pg');
const config = require('./config');

// Return DATE columns as 'YYYY-MM-DD' strings, not JS Dates shifted by time zone.
pg.types.setTypeParser(1082, v => v);
// Return NUMERIC as JS numbers (hours, accuracy) instead of strings.
pg.types.setTypeParser(1700, v => (v === null ? null : Number(v)));

const pool = new pg.Pool({
  connectionString: config.databaseUrl,
  ssl: config.databaseSsl ? { rejectUnauthorized: false } : false,
  max: 5,
});

// Builds "p_a => $1::int, p_b => $2::text" from { p_a: [value, 'int'], ... }.
// The casts let NULL values resolve to the right parameter types.
function namedArgs(args) {
  const names = Object.keys(args).filter(n => args[n][0] !== undefined);
  return {
    list: names.map((n, i) => `${n} => $${i + 1}::${args[n][1]}`).join(', '),
    params: names.map(n => args[n][0]),
  };
}

// Both helpers take an optional `db` (a client inside a transaction); default is the pool.

/** CALL a procedure and return its INOUT values as one object. */
async function callProc(name, args = {}, db = pool) {
  const { list, params } = namedArgs(args);
  const { rows } = await db.query(`CALL ${name}(${list})`, params);
  return rows[0] || {};
}

/** SELECT * FROM a query function and return all rows. */
async function selectFn(name, args = {}, db = pool) {
  const { list, params } = namedArgs(args);
  const { rows } = await db.query(`SELECT * FROM ${name}(${list})`, params);
  return rows;
}

/** Run fn(client) in one transaction: COMMIT if it resolves, ROLLBACK if it throws. */
async function withTransaction(fn) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}

module.exports = { pool, callProc, selectFn, withTransaction };
