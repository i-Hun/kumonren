-- Owner: packages/audit. Applied migrations are never edited; add a new file.
-- Every read of private data asks whether the same one is in the log since an
-- hour ago.
create index action_read on audit.action (target, actor, created_at)
where name = 'data.read';
