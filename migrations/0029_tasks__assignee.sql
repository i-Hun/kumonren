-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- Who a task is for. `created_assignee` and `created_review_required` are what
-- the task was created with: both change later, and a repeated create is compared
-- with the first values. A row of an older hub has no `created_review_required`:
-- nothing changed its `review_required`, so that is compared instead.
alter table tasks.task
  add column assignee text
    check (char_length(assignee) between 1 and 128),
  add column created_assignee text
    check (char_length(created_assignee) between 1 and 128),
  add column created_review_required boolean;

create index task_running_by_assignee on tasks.task (assignee, created_at)
  where status = 'running';

-- `result` is what a finished attempt produced, `note` what the owner wrote when
-- sending it back.
alter table tasks.claim
  add column result text check (char_length(result) <= 100000),
  add column note text check (char_length(note) <= 4000);
