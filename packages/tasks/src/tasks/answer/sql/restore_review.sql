-- A card that a person took over from a stopped review goes on: the agents
-- check its next result again.
update tasks.task set agent_review = true, review_stop = null,
  person_checks = false
where task_id = $1 and not agent_review and review_stop is not null;
