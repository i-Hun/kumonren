-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.

-- A reconnect or renewal replaces the grant. Resealing it does not.
alter table mcp_hub.person_key
  add column grant_version uuid not null default gen_random_uuid();
