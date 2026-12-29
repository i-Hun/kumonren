update tasks.task set person_checks = true
where board_id = $1 and task_id = $2 and review_required;
