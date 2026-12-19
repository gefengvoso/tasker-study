// All settings come from environment variables (Render -> Environment).
// Locally: copy .env.example to .env and run `npm run dev`.
function required(name) {
  const v = process.env[name];
  if (!v) throw new Error(`Missing environment variable ${name}`);
  return v;
}

module.exports = {
  port: Number(process.env.PORT) || 3000,
  databaseUrl: required('DATABASE_URL'),
  // Supabase requires TLS. Set DATABASE_SSL=false only for a local Postgres.
  databaseSsl: process.env.DATABASE_SSL !== 'false',
  jwtSecret: required('JWT_SECRET'),
  jwtExpiresIn: process.env.JWT_EXPIRES_IN || '8h',
  // Comma-separated list of browser origins allowed to call the API.
  corsOrigins: (process.env.CORS_ORIGIN || 'https://tasker-study.gefengvoso.workers.dev,http://localhost:8080')
    .split(',').map(s => s.trim()).filter(Boolean),
};
