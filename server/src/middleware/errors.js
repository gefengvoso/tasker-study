// Maps errors to HTTP status codes. The Stored Procedures raise errors with
// SQLSTATE codes (see supabase/05_procedures.sql):
//   P0002 no_data_found         -> 404
//   22023 invalid_parameter     -> 400
//   22P02 / 22007 / 22008       -> 400 (e.g. "abc" sent as a number or date)
//   23505 unique_violation      -> 409
//   23503 / 23514 FK or CHECK   -> 400
const STATUS_BY_SQLSTATE = {
  P0002: 404, 22023: 400, '22P02': 400, 22007: 400, 22008: 400, 23505: 409, 23503: 400, 23514: 400,
};

class HttpError extends Error {
  constructor(status, message, details) {
    super(message);
    this.status = status;
    this.details = details;
  }
}

function notFound(req, res) {
  res.status(404).json({ error: `No route ${req.method} ${req.path}` });
}

// eslint-disable-next-line no-unused-vars
function errorHandler(err, req, res, next) {
  if (err instanceof HttpError) {
    return res.status(err.status).json({ error: err.message, ...(err.details && { details: err.details }) });
  }
  if (err.type === 'entity.parse.failed') {
    return res.status(400).json({ error: 'Request body is not valid JSON' });
  }
  const status = STATUS_BY_SQLSTATE[err.code];
  if (status) return res.status(status).json({ error: err.message });
  console.error(err);
  return res.status(500).json({ error: 'Internal server error' });
}

// Wraps an async route so a rejected promise reaches errorHandler (Express 4).
const asyncRoute = fn => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

module.exports = { HttpError, notFound, errorHandler, asyncRoute };
