// Express app (exported separately from index.js so tests can run it without a port).
const express = require('express');
const cors = require('cors');
const config = require('./config');
const { pool } = require('./db');
const requireAuth = require('./middleware/requireAuth');
const { notFound, errorHandler, asyncRoute } = require('./middleware/errors');
const authRoutes = require('./routes/auth');
const taskRoutes = require('./routes/tasks');
const { timeReports, reports } = require('./routes/hours');
const ingestRoutes = require('./routes/ingest');
const draftRoutes = require('./routes/drafts');

const app = express();
app.disable('x-powered-by');
app.use(cors({ origin: config.corsOrigins, allowedHeaders: ['Content-Type', 'Authorization'] }));
app.use(express.json({ limit: '1mb' }));

// Public
app.get('/api/health', asyncRoute(async (req, res) => {
  await pool.query('SELECT 1');
  res.json({ status: 'ok', db: 'ok', time: new Date().toISOString() });
}));
app.use('/api/auth', authRoutes);
// Machine route for the Gmail Apps Script, protected by X-Ingest-Key instead of a JWT
app.use('/api/ingest', ingestRoutes);

// Protected: everything below needs a valid JWT
app.use('/api/tasks', requireAuth, taskRoutes);
app.use('/api/time-reports', requireAuth, timeReports);
app.use('/api/reports', requireAuth, reports);
app.use('/api/drafts', requireAuth, draftRoutes);

app.use(notFound);
app.use(errorHandler);

module.exports = app;
