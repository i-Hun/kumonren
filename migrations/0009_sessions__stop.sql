-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- Stop is a wish of a person: the engine that holds the turn reads it later and
-- then the turn ends as `stopped`.
alter table sessions.turn
  add column stop_requested_at timestamptz,
  drop constraint turn_state_check,
  add constraint turn_state_check check (state in ('running', 'done', 'failed', 'stopped')),
  add constraint stopped_turn_was_asked check (state <> 'stopped' or stop_requested_at is not null),
  -- No answer and no failure after Stop, whatever the code does.
  add constraint asked_turn_only_stops check (stop_requested_at is null or state in ('running', 'stopped'));
