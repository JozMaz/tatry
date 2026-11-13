-- Accounts and saved routes of the Tatry app. Deliberately minimal: no names, no profiles.

CREATE TABLE users (
  id             TEXT PRIMARY KEY,       -- random UUID
  email          TEXT,                   -- lower case; e-mail accounts, or the verified e-mail Apple / Google gave
  email_verified INTEGER NOT NULL DEFAULT 0,
  password_hash  TEXT,                   -- e-mail accounts only: scrypt$N$r$p$salt$key
  created_at     INTEGER NOT NULL        -- ms since epoch
);
CREATE UNIQUE INDEX users_email ON users(email) WHERE email IS NOT NULL;

-- 6-digit codes sent by e-mail (stored hashed): 'verify' after registration, 'reset' for a new password
CREATE TABLE email_codes (
  user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose    TEXT NOT NULL,
  code_hash  TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts   INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, purpose)
);

CREATE TABLE identities (
  provider      TEXT NOT NULL,           -- 'apple' | 'google'
  subject       TEXT NOT NULL,           -- the provider's stable user id
  user_id       TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  client_id     TEXT,                    -- Apple: app / service id the user signed in with
  refresh_token TEXT,                    -- Apple only: needed to revoke the sign-in when the account is deleted
  created_at    INTEGER NOT NULL,
  PRIMARY KEY (provider, subject)
);
CREATE INDEX identities_user ON identities(user_id);

CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,           -- SHA-256 of the bearer token; the token itself is never stored
  user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  last_used  INTEGER NOT NULL
);
CREATE INDEX sessions_user ON sessions(user_id);

-- One row per saved route. `data` is the app's JSON (opaque to the server); a deleted route stays
-- as a tombstone (deleted = 1, data = NULL) so that the user's other devices learn about it.
-- `rev` grows with every change of the user's routes – the sync cursor.
CREATE TABLE routes (
  user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id         TEXT NOT NULL,              -- the route's UUID (lower case)
  updated_at INTEGER NOT NULL,           -- ms, set by the device that changed it (last writer wins)
  deleted    INTEGER NOT NULL DEFAULT 0,
  data       TEXT,
  rev        INTEGER NOT NULL,
  PRIMARY KEY (user_id, id)
);
CREATE INDEX routes_user_rev ON routes(user_id, rev);
