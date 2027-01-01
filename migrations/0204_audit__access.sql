-- Owner: packages/audit. Applied migrations are never edited; add a new file.
-- As `action_read` of 0197: whoever opens a conversation is in the log once an
-- hour, and each opening asks whether they are.
create index action_access on audit.action (target, actor, created_at)
where name = 'conversation.access';
