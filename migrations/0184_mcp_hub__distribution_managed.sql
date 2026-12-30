-- Owner: packages/mcp_hub. Applied migrations are never edited; add a new file.
alter table mcp_hub.server
  add column distribution_managed boolean not null default false;
