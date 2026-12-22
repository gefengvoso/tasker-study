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
  // E-mail intake (plan step 5). INGEST_API_KEY is the shared secret the Gmail
  // Apps Script sends in the X-Ingest-Key header; without it the route is off.
  ingestApiKey: process.env.INGEST_API_KEY || '',
  // AI provider for e-mail classification: gemini (default) or claude.
  aiProvider: (process.env.AI_PROVIDER || 'gemini').toLowerCase(),
  geminiApiKey: process.env.GEMINI_API_KEY || '',
  geminiModel: process.env.GEMINI_MODEL || 'gemini-3.5-flash-lite',
  anthropicApiKey: process.env.ANTHROPIC_API_KEY || '',
  claudeModel: process.env.CLAUDE_MODEL || 'claude-haiku-5-5',
  corsOrigins: (process.env.CORS_ORIGIN || 'https://tasker-study.gefengvoso.workers.dev,http://localhost:8080')
    .split(',').map(s => s.trim()).filter(Boolean),
};
