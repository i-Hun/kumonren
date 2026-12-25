-- Owner: packages/mcp_calls. Applied migrations are never edited; add a new file.

-- The lines of a plan: calls that depend on each other and go one at a time.
-- The records of the calls themselves stay in mcp_calls.call and approvals.send.
create table mcp_calls.step (
  turn_id text not null check (turn_id <> ''),
  -- The id of the call that brought the plan.
  list_id text not null check (list_id <> ''),
  number integer not null check (number > 0),
  -- Of the line in the file.
  digest text not null check (digest <> ''),
  -- The places in its answer from which later lines take values.
  wanted text[] not null,
  -- When its answer was what the line expects. The next line waits for that.
  done_at timestamptz,
  -- The wanted values: a JSON object of places.
  found text,
  primary key (turn_id, list_id, number),
  check ((done_at is null) = (found is null))
);
