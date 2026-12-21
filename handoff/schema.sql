CREATE TABLE agents (
  agent_id text PRIMARY KEY,
  kind text NOT NULL CHECK (kind IN ('personal', 'team')),
  team_id text,
  owner text
);
INSERT INTO agents VALUES
  ('analyst', 'personal', NULL, 'alice'),
  ('review-agent', 'team', 'beta', NULL),
  ('other', 'personal', NULL, 'alice'),
  ('bob-analyst', 'personal', NULL, 'bob');

CREATE TABLE bindings (
  user_id text NOT NULL,
  agent_id text NOT NULL,
  family text NOT NULL CHECK (family IN ('personal', 'team', 'review')),
  PRIMARY KEY (user_id, agent_id, family)
);
INSERT INTO bindings VALUES
  ('alice', 'analyst', 'personal'),
  ('alice', 'other', 'personal'),
  ('bob', 'bob-analyst', 'personal'),
  ('team-beta', 'review-agent', 'team'),
  ('rev-1', 'board', 'review'),
  ('rev-2', 'board', 'review');

CREATE TABLE runtime_secret (
  secret_id text PRIMARY KEY,
  secret text NOT NULL
);

CREATE TABLE sessions (
  session_id text PRIMARY KEY,
  user_id text NOT NULL,
  agent_id text NOT NULL,
  family text NOT NULL,
  signature text NOT NULL,
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (user_id, agent_id, family)
    REFERENCES bindings(user_id, agent_id, family)
);

CREATE TABLE slots (
  agent_id text PRIMARY KEY REFERENCES agents,
  active_call_id text,
  version integer NOT NULL DEFAULT 0
);
INSERT INTO slots VALUES ('review-agent', NULL, 0);

CREATE TABLE cards (
  card_id text PRIMARY KEY,
  agent_id text NOT NULL REFERENCES agents,
  principal text NOT NULL,
  planner_owner text NOT NULL,
  call_id text UNIQUE,
  question text NOT NULL,
  title text NOT NULL,
  state text NOT NULL,
  version integer NOT NULL DEFAULT 0,
  review_revision integer NOT NULL DEFAULT 0,
  reviewer text,
  current_run_id text,
  result_revision integer NOT NULL DEFAULT 0,
  evidence_digest text
);

CREATE TABLE blockers (
  card_id text NOT NULL REFERENCES cards,
  blocker_card_id text NOT NULL REFERENCES cards,
  PRIMARY KEY (card_id, blocker_card_id)
);

CREATE TABLE calls (
  call_id text PRIMARY KEY,
  chain_id text NOT NULL,
  caller_agent text NOT NULL,
  target_agent text NOT NULL,
  principal text NOT NULL,
  question text NOT NULL,
  state text NOT NULL,
  run_id text,
  card_id text,
  result_revision integer,
  caller_session text,
  ack boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE runs (
  run_id text PRIMARY KEY,
  card_id text NOT NULL REFERENCES cards,
  call_id text UNIQUE REFERENCES calls,
  agent_id text NOT NULL,
  principal text NOT NULL,
  payer text NOT NULL,
  model text NOT NULL,
  maximum integer NOT NULL,
  state text NOT NULL,
  intent_id text NOT NULL,
  UNIQUE (card_id, intent_id)
);

CREATE TABLE reservations (
  reservation_id text PRIMARY KEY,
  run_id text UNIQUE NOT NULL REFERENCES runs,
  payer text NOT NULL,
  model text NOT NULL,
  maximum integer NOT NULL,
  state text NOT NULL
);

CREATE TABLE queue (
  queue_id text PRIMARY KEY,
  run_id text UNIQUE NOT NULL REFERENCES runs,
  agent_id text NOT NULL,
  state text NOT NULL,
  position bigserial
);

CREATE TABLE planner_steps (
  card_id text NOT NULL REFERENCES cards,
  idx integer NOT NULL,
  op text NOT NULL,
  output text,
  executed_at timestamptz,
  PRIMARY KEY (card_id, idx)
);

CREATE TABLE results (
  call_id text PRIMARY KEY REFERENCES calls,
  card_id text NOT NULL,
  run_id text NOT NULL,
  revision integer NOT NULL,
  digest text NOT NULL,
  payload text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE inbox (
  inbox_id text PRIMARY KEY,
  call_id text NOT NULL REFERENCES calls,
  principal text NOT NULL,
  agent_id text NOT NULL,
  digest text NOT NULL,
  payload text NOT NULL,
  delivered_at timestamptz,
  UNIQUE (call_id, agent_id)
);

CREATE TABLE charges (
  charge_id text PRIMARY KEY,
  call_id text UNIQUE NOT NULL REFERENCES calls,
  run_id text NOT NULL,
  amount integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE reviews (
  review_id text PRIMARY KEY,
  card_id text NOT NULL REFERENCES cards,
  run_id text NOT NULL,
  result_revision integer NOT NULL,
  digest text NOT NULL,
  reviewer text NOT NULL,
  state text NOT NULL,
  revision integer NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE task_events (
  seq bigserial PRIMARY KEY,
  card_id text NOT NULL REFERENCES cards,
  kind text NOT NULL,
  audience text NOT NULL CHECK (audience IN ('shared', 'planner')),
  payload text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
