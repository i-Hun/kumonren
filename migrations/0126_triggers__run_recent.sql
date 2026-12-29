-- The look back for an equal event of a trigger with a token.
create index run_recent on triggers.run (trigger_id, planned_at);
