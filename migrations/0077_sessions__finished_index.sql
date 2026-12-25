-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- The load that the operator sees counts the turns that ended lately.
create index turn_finished on sessions.turn (finished_at);
