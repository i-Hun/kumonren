-- Owner: packages/audit. Applied migrations are never edited; add a new file.
-- As `action_read` of 0197: whoever reads a conversation is in the log once an
-- hour, and each reading asks whether they are. Writes to the log wait while it
-- is built: 2 to 10 seconds for 3 million entries, the longer the more of them
-- are openings.
create index action_access on audit.action (target, actor, created_at)
where name = 'conversation.access';
