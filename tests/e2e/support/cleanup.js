// Removes everything the tests created (subjects / descriptions start with "E2E ").
const { PREFIX } = require('./env');

module.exports = async db => {
  const like = `${PREFIX}%`;
  await db.query(`DELETE FROM "time_reports" WHERE "mission_description" LIKE $1`, [like]);
  await db.query(`DELETE FROM "Tasks" WHERE "Subject" LIKE $1`, [like]);
};
