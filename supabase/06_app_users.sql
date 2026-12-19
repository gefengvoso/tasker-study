-- ================================================================
-- Tasker (STUDY COPY) — application users for our own login + JWT
-- File 6  |  Run AFTER 05_procedures.sql
--
-- Implementation-stage requirement 5 ("Login + JWT + protected route").
-- POST /api/auth/login in the API server:
--   1. SELECT * FROM sp_get_user_by_email($1)
--   2. bcrypt.compare(password, password_hash)
--   3. jwt.sign({ sub: id, email, role }, JWT_SECRET, { expiresIn: '8h' })
--   4. CALL sp_record_login(id)
--
-- Passwords are stored ONLY as bcrypt hashes (pgcrypto crypt + gen_salt('bf')
-- produces the same $2a$ format that the Node bcrypt/bcryptjs libraries
-- verify). No user or password is committed to this repo: create the demo
-- user yourself with sp_create_app_user (see the bottom of this file).
--
-- Idempotent: safe to run twice.
-- ================================================================

SET search_path = public;

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

CREATE TABLE IF NOT EXISTS "app_users" (
  "id"            serial      PRIMARY KEY,
  "email"         text        NOT NULL,
  "password_hash" text        NOT NULL,
  "full_name"     text        NOT NULL DEFAULT '',
  "role"          text        NOT NULL DEFAULT 'user'
    CHECK ("role" IN ('admin', 'user')),
  "is_active"     boolean     NOT NULL DEFAULT true,
  "created_at"    timestamptz NOT NULL DEFAULT now(),
  "last_login_at" timestamptz,
  CONSTRAINT app_users_email_format CHECK ("email" ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')
);
-- E-mail is unique regardless of letter case.
CREATE UNIQUE INDEX IF NOT EXISTS app_users_email_lower_uq ON "app_users" (lower("email"));

-- RLS on and NO policy: the browser roles can never read the hashes.
-- The API server connects as the owner and is not affected.
ALTER TABLE "app_users" ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON "app_users" FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE "app_users_id_seq" FROM PUBLIC, anon, authenticated;

-- Login lookup (active users only). Returns 0 or 1 row.
CREATE OR REPLACE FUNCTION sp_get_user_by_email(
  p_email text
) RETURNS TABLE (
  id            int,
  email         text,
  password_hash text,
  full_name     text,
  role          text
) LANGUAGE sql STABLE AS $$
  SELECT u."id", u."email", u."password_hash", u."full_name", u."role"
    FROM "app_users" u
   WHERE lower(u."email") = lower(btrim(p_email))
     AND u."is_active"
$$;

-- Stamp the last successful login.
CREATE OR REPLACE PROCEDURE sp_record_login(
  p_user_id int
) LANGUAGE plpgsql AS $$
BEGIN
  UPDATE "app_users" SET "last_login_at" = now() WHERE "id" = p_user_id;
END $$;

-- Create or reset a user. The plain password is hashed here and never stored.
CREATE OR REPLACE PROCEDURE sp_create_app_user(
  INOUT p_user_id int,             -- pass NULL; returns the user id
  p_email         text,
  p_password      text,
  p_full_name     text DEFAULT '',
  p_role          text DEFAULT 'user'
) LANGUAGE plpgsql AS $$
BEGIN
  IF p_password IS NULL OR length(p_password) < 8 THEN
    RAISE EXCEPTION 'password must be at least 8 characters' USING ERRCODE = '22023';
  END IF;

  INSERT INTO "app_users" ("email", "password_hash", "full_name", "role")
  VALUES (lower(btrim(p_email)), extensions.crypt(p_password, extensions.gen_salt('bf', 10)),
          COALESCE(p_full_name, ''), COALESCE(p_role, 'user'))
  ON CONFLICT (lower("email")) DO UPDATE
     SET "password_hash" = EXCLUDED."password_hash",
         "full_name"     = EXCLUDED."full_name",
         "role"          = EXCLUDED."role",
         "is_active"     = true
  RETURNING "id" INTO p_user_id;
END $$;

REVOKE ALL ON FUNCTION  sp_get_user_by_email(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON PROCEDURE sp_record_login(int)       FROM PUBLIC, anon, authenticated;
REVOKE ALL ON PROCEDURE sp_create_app_user(int, text, text, text, text) FROM PUBLIC, anon, authenticated;
ALTER FUNCTION  sp_get_user_by_email(text) SET search_path = public;
ALTER PROCEDURE sp_record_login(int)       SET search_path = public;
ALTER PROCEDURE sp_create_app_user(int, text, text, text, text) SET search_path = public;

-- ================================================================
-- Create the demo user (run once in the SQL Editor, do NOT commit the password).
-- Use the same e-mail + password as the Supabase Auth user, so the
-- login form can sign in to both with one entry:
--
--   CALL sp_create_app_user(NULL, 'demo.user@studydemo.example', '<password>', 'Demo User', 'admin');
--
-- Check:  SELECT id, email, role FROM sp_get_user_by_email('demo.user@studydemo.example');
-- ================================================================
