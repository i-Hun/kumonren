-- Owner: packages/triggers. Applied migrations are never edited; add a new file.

-- A command that the engine runs before the model. Only a run whose command does
-- not end with 0 calls the model.
alter table triggers.trigger add column script text;

-- Where a run with a command went, so that the claim of its turn finds it.
alter table triggers.run
  add column session_id text,
  add column message text;

create index run_of_session on triggers.run (session_id) where session_id is not null;
