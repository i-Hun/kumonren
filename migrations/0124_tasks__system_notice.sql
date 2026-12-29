-- Owner: packages/tasks. Which of its own notices the hub wrote. Null for words
-- of a person or an agent, also when they read the same, and for older rows.
alter table tasks.task add column block_code text;
alter table tasks.claim add column notice_code text;
