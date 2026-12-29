-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- A rough idea that the agent of its creating conversation may work out
-- is a notice like the others.
alter table tasks.notice drop constraint notice_event_check;
alter table tasks.notice add constraint notice_event_check
  check (event in ('question', 'blocked', 'review', 'done', 'cancelled', 'idea'));
