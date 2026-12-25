-- Owner: packages/api_keys. Applied migrations are never edited; add a new file.
create schema api_keys;

-- A key with which a program asks one agent, for a person or for a team. The hub
-- shows its secret once and keeps only the digest. `owner` is `person/<id>` or
-- `team/<name>`. `team` says whose agent it asks: none for the person's own.
-- `agent` is a written one, as `scope/name`, none for the one everybody has.
create table api_keys.program_key (
  id text primary key check (id ~ '^[0-9a-f]{16}$'),
  digest text not null unique check (digest ~ '^[0-9a-f]{64}$'),
  owner text not null check (owner ~ '^(person|team)/.+$'),
  -- The request that made the key, so that a repeat makes no second one.
  request_key text not null,
  name text not null,
  team text,
  agent text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  -- The last request.
  used_at timestamptz,
  constraint request_key_once_per_owner unique (owner, request_key),
  constraint key_of_a_team_asks_its_agent
    check (owner not like 'team/%' or team is not distinct from substr(owner, 6))
);

-- The requests of an owner in one minute, with all their keys together.
create table api_keys.owner_minute (
  owner text primary key,
  minute timestamptz not null,
  requests integer not null
);

-- The conversations of a key. It pays for them, and their turns end with it.
create table api_keys.session (
  session_id text primary key,
  key_id text not null references api_keys.program_key (id)
);
