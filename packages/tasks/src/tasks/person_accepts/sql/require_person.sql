-- As the choice of a person when the card is made: it stays with the card.
update tasks.task
set review_required = true, person_checks = true,
  created_review_required = coalesce(created_review_required, review_required)
where board_id = $1 and task_id = $2 and assignee = 'agent' and not agent_review
  and status in ('todo', 'ready', 'running', 'blocked');
