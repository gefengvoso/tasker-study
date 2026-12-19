// Time reports (input screen 2) and the hours summary (output screen 2).
//   POST /api/time-reports   -> sp_add_time_report
//   GET  /api/reports/hours  -> sp_get_hours_summary   ?from=YYYY-MM-DD&to=YYYY-MM-DD&project=<id>
const express = require('express');
const { callProc, selectFn } = require('../db');
const { HttpError, asyncRoute } = require('../middleware/errors');
const { validateTimeReport, isDate, isPosInt } = require('../validate');

const timeReports = express.Router();
const reports = express.Router();

const orNull = v => (v === undefined || v === '' ? null : v);

timeReports.post('/', asyncRoute(async (req, res) => {
  const b = req.body || {};
  const errors = validateTimeReport(b);
  if (errors.length) throw new HttpError(400, 'Invalid time report', errors);

  const { p_report_id: id } = await callProc('sp_add_time_report', {
    p_report_id: [null, 'int'],
    p_date: [b.date, 'date'],
    p_start_time: [b.start_time, 'text'],
    p_end_time: [b.end_time, 'text'],
    p_task_id: [orNull(b.task_id), 'text'],
    p_subtask_id: [orNull(b.subtask_id), 'text'],
    p_description: [orNull(b.description), 'text'],
    p_end_date: [orNull(b.end_date), 'date'],
  });
  res.status(201).json({ id });
}));

reports.get('/hours', asyncRoute(async (req, res) => {
  const { from, to, project } = req.query;
  if (from && !isDate(from)) throw new HttpError(400, 'from must be YYYY-MM-DD');
  if (to && !isDate(to)) throw new HttpError(400, 'to must be YYYY-MM-DD');
  if (project && !isPosInt(project)) throw new HttpError(400, 'project must be a positive integer');

  const rows = await selectFn('sp_get_hours_summary', {
    p_from: [orNull(from), 'date'],
    p_to: [orNull(to), 'date'],
    p_project_id: [project ? Number(project) : null, 'int'],
  });
  const total = rows.reduce((s, r) => s + Number(r.total_hours || 0), 0);
  res.json({ total_hours: Math.round(total * 100) / 100, rows });
}));

module.exports = { timeReports, reports };
