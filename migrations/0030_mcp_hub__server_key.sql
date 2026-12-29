-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.

-- The key that a server wants from us, encrypted. The secret that opens it is
-- not in the database.
create table mcp_hub.server_key (
  server text primary key references mcp_hub.server (name),
  -- The HTTP header that carries it.
  header text not null check (header <> ''),
  -- The address that it is for. A server that moved gets no key.
  url text not null check (url <> ''),
  sealed bytea not null,
  changed_by text not null check (changed_by <> ''),
  changed_at timestamptz not null default clock_timestamp()
);
