-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.

-- Who of those in the scope of a server may use it: everybody, or only these
-- teams, as `team/NAME`.
alter table mcp_hub.server
  add column teams text[] check (cardinality(teams) > 0);
