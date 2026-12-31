-- The reviewers have approved this submission; a person decides about it.
update tasks.task
set agent_review = false, review_class = 'legacy', person_checks = true
where board_id = $1 and task_id = $2 and claim_no = $3 and status = 'review'
  and agent_review and review_stop is null;
