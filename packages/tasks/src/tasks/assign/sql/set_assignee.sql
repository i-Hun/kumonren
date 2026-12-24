-- An empty assignee stands for nobody. The right side reads the row as it was, so
-- a row of an older hub keeps the review rule that it was created with.
update tasks.task
set
  assignee = nullif($2, ''),
  review_required = $3,
  created_review_required = coalesce(created_review_required, review_required),
  assignment_no = assignment_no + 1
where task_id = $1;
