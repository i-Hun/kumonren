-- The same task id at the same moment waits here and then inserts nothing; the
-- caller compares it with the stored row. An empty assignee stands for nobody.
insert into tasks.task (
  task_id, board_id, title, body, review_required, created_parents, status,
  assignee, created_assignee, created_review_required,
  card_model, created_model, chat_model, priority, created_priority
)
values (
  $1, $2, $3, $4, $5, $6, 'todo', nullif($7, ''), nullif($7, ''), $5,
  nullif($8, ''), nullif($8, ''), nullif($9, ''), $10, $10
)
on conflict (task_id) do nothing;
