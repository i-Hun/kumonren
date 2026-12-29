-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- Cards already done have no recorded completion time.
alter table tasks.task add column completed_at timestamptz;

create index task_board_completion on tasks.task (board_id, completed_at)
  where status = 'done';
