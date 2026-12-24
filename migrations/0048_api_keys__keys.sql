-- Owner: packages/api_keys. Applied migrations are never edited; add a new file.
create schema api_keys;

-- A key of a person or of a team. Only the digest of its secret is kept. A key
-- is never removed: who made it and who ended it stay readable.
create table api_keys.key (
  id text primary key,
  digest bytea not null unique,
  owner text not null,
  name text not null,
  access text not null,
  created_by text not null,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  constraint owner_has_a_known_form check (owner ~ '^(person|team)/.+$'),
  constraint access_is_known check (access in ('read', 'write'))
);

create index key_by_owner on api_keys.key (owner);

-- Requests of one owner in the current minute, shared by all their keys and by
-- all copies of the hub.
create table api_keys.request_window (
  owner text primary key,
  minute bigint not null,
  used integer not null
);
