-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- A turn of a team session has a sandbox of its own, named after it. The hub
-- removes it after the turn and writes down when nothing can bring it back.

-- OpenShell takes no name longer than 19 characters, so 17 of the random
-- characters of the turn id are used.
create function sessions.turn_sandbox(turn_id text) returns text
  language sql immutable as $$ select 't-' || left(turn_id, 17) $$;

alter table sessions.turn add column sandbox_removed_at timestamptz;

create index turn_sandbox_to_remove on sessions.turn (turn_id)
  where sandbox_name = sessions.turn_sandbox(turn_id) and sandbox_removed_at is null;
