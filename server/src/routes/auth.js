// POST /api/auth/login  -> { token, user }
// GET  /api/auth/me     -> the user inside the token (protected)
const express = require('express');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const config = require('../config');
const { callProc, selectFn } = require('../db');
const { HttpError, asyncRoute } = require('../middleware/errors');
const requireAuth = require('../middleware/requireAuth');
const { validateLogin } = require('../validate');

const router = express.Router();

// Compared against when the e-mail is unknown, so a wrong e-mail and a wrong
// password take the same time and return the same message.
const DUMMY_HASH = bcrypt.hashSync('not-a-real-password', 10);

router.post('/login', asyncRoute(async (req, res) => {
  const errors = validateLogin(req.body || {});
  if (errors.length) throw new HttpError(400, 'Invalid login request', errors);

  const [user] = await selectFn('sp_get_user_by_email', { p_email: [req.body.email, 'text'] });
  const ok = await bcrypt.compare(req.body.password, user ? user.password_hash : DUMMY_HASH);
  if (!user || !ok) throw new HttpError(401, 'Wrong e-mail or password');

  const token = jwt.sign(
    { sub: String(user.id), email: user.email, role: user.role, name: user.full_name },
    config.jwtSecret,
    { expiresIn: config.jwtExpiresIn, algorithm: 'HS256' },
  );
  await callProc('sp_record_login', { p_user_id: [user.id, 'int'] });

  res.json({
    token,
    expires_in: config.jwtExpiresIn,
    user: { id: user.id, email: user.email, name: user.full_name, role: user.role },
  });
}));

router.get('/me', requireAuth, (req, res) => res.json({ user: req.user }));

module.exports = router;
