-- An empty assignee stands for nobody. The right side reads the row as it was, so
-- a row of an older hub keeps the review rule that it was created with.
update tasks.task
set
  assignee = nullif($2, ''),
  board_position = case when board_id like 'person/%'
    and (assignee = 'draft' or $2 = 'draft') then null else board_position end,
  review_required = $3,
  created_review_required = coalesce(created_review_required, review_required),
  assignment_no = assignment_no + 1
where task_id = $1;
