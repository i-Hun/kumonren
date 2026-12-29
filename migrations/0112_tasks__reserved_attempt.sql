-- Owner: packages/tasks. A split reserves the task id before the card exists.
-- Quarantine must be able to stop that first attempt before recovery creates it.
alter table tasks.stopped_attempt
  drop constraint stopped_attempt_task_id_fkey;
