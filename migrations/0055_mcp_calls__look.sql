-- Owner: packages/mcp_calls. Applied migrations are never edited; add a new file.

-- A line of a plan that waits looks again and again, each time with a call of its
-- own.
alter table mcp_calls.step
  -- How many looks are over. None of them ended the wait.
  add column looks integer not null default 0 check (looks >= 0),
  -- When the next look may come, and when no further one may.
  add column look_at timestamptz,
  add column give_up_at timestamptz,
  add check ((look_at is null) = (looks = 0)),
  add check ((give_up_at is null) = (looks = 0));
