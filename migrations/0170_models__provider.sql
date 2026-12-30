-- Owner: packages/models. The providers of models that an administrator keeps in
-- the web UI. A key is sealed with the vault of the hub, bound to the name here.
create table models.provider (
  name text primary key check (name ~ '^[a-z0-9][a-z0-9-]{0,39}$'),
  kind text not null check (
    kind in ('openai', 'anthropic', 'gemini', 'bedrock', 'azure', 'vertex')
  ),
  address text not null,
  region text not null,
  project text not null,
  sign_in text not null check (sign_in in ('key', 'role')),
  -- The cloud role that signs in, empty for the identity of the model gateway
  -- itself. Only with `role`.
  role text not null,
  -- Empty with `role`.
  sealed_key bytea not null,
  -- [{"name": "...", "settings": {"context_tokens": "128000", ...}}, ...]
  models jsonb not null check (jsonb_typeof(models) = 'array'),
  -- Raised by every change, so that two people do not overwrite each other.
  revision integer not null default 1,
  changed_at timestamptz not null default clock_timestamp(),
  check ((sign_in = 'key') = (sealed_key <> '') and (sign_in = 'role' or role = ''))
);
