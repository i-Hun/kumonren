-- Owner: packages/mcp_calls. Applied migrations are never edited; add a new file.

-- For what the hub tells the person about a plan when its turn ends.
alter table mcp_calls.step
  add column tool text not null default '',
  -- Why the plan ended with this line, which never got done.
  add column stopped text,
  add check (stopped is null or done_at is null);
