-- Owner: packages/api_keys. Applied migrations are never edited; add a new file.
create schema api_keys;

-- A key with which a program asks one agent of a person. The hub shows its
-- secret once and keeps only the digest. No team means the person's own agent,
-- and no agent, as `scope/name`, the one that everybody has.
create table api_keys.program_key (
  id text primary key check (id ~ '^[0-9a-f]{16}$'),
  digest text not null unique check (digest ~ '^[0-9a-f]{64}$'),
  person_id text not null,
  -- The request that made the key, so that a repeat makes no second one.
  request_key text not null,
  name text not null,
  team text,
  agent text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  -- The last request, and how many there were in the same minute.
  used_at timestamptz,
  requests integer not null default 0,
  constraint request_key_once_per_person unique (person_id, request_key)
);

-- The conversations of a key. It pays for them, and their turns end with it.
create table api_keys.session (
  session_id text primary key,
  key_id text not null references api_keys.program_key (id)
);
