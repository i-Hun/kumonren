-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- A turn of a team session has a sandbox of its own, `turn-<turn_id>`. The hub
-- removes it after the turn and writes down when nothing can bring it back.
alter table sessions.turn add column sandbox_removed_at timestamptz;

create index turn_sandbox_to_remove on sessions.turn (turn_id)
  where sandbox_name = 'turn-' || turn_id and sandbox_removed_at is null;
