-- Whether the agent works on a card in this turn without a person, or reviews
-- one. A turn of a chat that goes through its own plan is not such work.
select exists (
  select 1 from tasks.thread_run r
  join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
  where r.turn_id = $1 and starts_with(c.worker_id, 'agent/')
) or exists (
  select 1 from tasks.claim where verification_turn = $1 or review_turn = $1
) as works;
