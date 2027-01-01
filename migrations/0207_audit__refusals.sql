-- Owner: packages/audit. Applied migrations are never edited; add a new file.
-- A stranger's refusal is in the log once an hour, and each one asks whether it
-- is. Writes to the log wait while this is built.
create index action_anonymous on audit.action (target, name, created_at)
where actor = 'anonymous';
