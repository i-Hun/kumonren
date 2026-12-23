-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- A turn that waits for a person is running and has no live lease. Until this
-- time no engine gets it; an answer clears it.
alter table sessions.turn add column waiting_until timestamptz;
