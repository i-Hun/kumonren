-- The same task id at the same moment waits here and then inserts nothing; the
-- caller compares it with the stored row.
insert into tasks.task (
  task_id, board_id, title, body, review_required, created_parents, status
)
values ($1, $2, $3, $4, $5, $6, 'todo')
on conflict (task_id) do nothing;
