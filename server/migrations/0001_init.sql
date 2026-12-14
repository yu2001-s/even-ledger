-- Even's ledger. Amounts are integer minor units of their row's currency
-- (see src/domain/money.ts). Timestamps are ISO 8601 UTC strings; expense
-- dates are calendar dates (YYYY-MM-DD).

CREATE TABLE users (
  id TEXT PRIMARY KEY,
  apple_sub TEXT UNIQUE,
  email TEXT,
  name TEXT NOT NULL,
  default_currency TEXT NOT NULL DEFAULT 'TWD',
  personal_group_id TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

-- App sessions and personal access tokens for agents; only hashes are stored.
CREATE TABLE tokens (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('session', 'pat')),
  token_hash TEXT NOT NULL UNIQUE,
  label TEXT,
  created_at TEXT NOT NULL,
  last_used_at TEXT
);
CREATE INDEX tokens_user ON tokens (user_id, kind);

CREATE TABLE groups (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL CHECK (kind IN ('shared', 'personal')),
  name TEXT NOT NULL,
  emoji TEXT,
  default_currency TEXT NOT NULL,
  simplify_debts INTEGER NOT NULL DEFAULT 1,
  created_by TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  archived_at TEXT
);

-- A person inside one group: a user, or a placeholder (user_id NULL) that an
-- invite can let someone claim later. Members who leave keep their history.
CREATE TABLE members (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  name TEXT NOT NULL,
  position INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  left_at TEXT
);
CREATE UNIQUE INDEX members_group_user ON members (group_id, user_id) WHERE user_id IS NOT NULL;
CREATE INDEX members_user ON members (user_id);
CREATE INDEX members_group ON members (group_id);

CREATE TABLE invites (
  code TEXT PRIMARY KEY,
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  member_id TEXT REFERENCES members(id) ON DELETE CASCADE,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);

CREATE TABLE expenses (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('expense', 'payment')),
  description TEXT NOT NULL,
  category TEXT NOT NULL,
  currency TEXT NOT NULL,
  amount INTEGER NOT NULL,
  date TEXT NOT NULL,
  note TEXT NOT NULL DEFAULT '',
  split_method TEXT NOT NULL,
  created_by TEXT,
  created_via TEXT NOT NULL,
  created_agent TEXT,
  updated_by TEXT,
  updated_via TEXT,
  updated_agent TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);
CREATE INDEX expenses_group_date ON expenses (group_id, date DESC, created_at DESC, id DESC);

CREATE TABLE expense_payers (
  expense_id TEXT NOT NULL REFERENCES expenses(id) ON DELETE CASCADE,
  member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  position INTEGER NOT NULL,
  amount INTEGER NOT NULL,
  PRIMARY KEY (expense_id, member_id)
);
CREATE INDEX expense_payers_member ON expense_payers (member_id);

CREATE TABLE expense_splits (
  expense_id TEXT NOT NULL REFERENCES expenses(id) ON DELETE CASCADE,
  member_id TEXT NOT NULL REFERENCES members(id) ON DELETE CASCADE,
  position INTEGER NOT NULL,
  value TEXT,
  amount INTEGER NOT NULL,
  PRIMARY KEY (expense_id, member_id)
);
CREATE INDEX expense_splits_member ON expense_splits (member_id);

-- Feed of changes. `details` is JSON used to render the summary in the
-- reader's language.
CREATE TABLE activity (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  action TEXT NOT NULL,
  details TEXT NOT NULL,
  actor_user_id TEXT,
  actor_name TEXT NOT NULL,
  via TEXT NOT NULL,
  agent_name TEXT,
  expense_id TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX activity_group ON activity (group_id, created_at DESC, id DESC);

-- Agents waiting for a person to approve them in the app (OAuth /authorize).
-- In D1 rather than KV so the waiting page sees the phone's approval at once.
CREATE TABLE agent_connections (
  id TEXT PRIMARY KEY,
  code TEXT NOT NULL UNIQUE,
  handle_hash TEXT NOT NULL,
  client_name TEXT NOT NULL,
  client_domain TEXT,
  redirect_host TEXT NOT NULL,
  redirect_is_loopback INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'denied')),
  user_id TEXT REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);
