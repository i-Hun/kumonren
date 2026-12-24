-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.

-- The servers behind the gateway. A name is unique in the installation: the
-- gateway and the model know a server by it. What a server offers is a version
-- of the registry record with this scope and name.
create table mcp_hub.server (
  name text primary key check (name ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'),
  scope text not null check (scope <> ''),
  -- A server that is switched off is absent for everybody.
  enabled boolean not null default true,
  created_at timestamptz not null default clock_timestamp()
);
