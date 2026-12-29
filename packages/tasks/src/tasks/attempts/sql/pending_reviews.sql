-- A send-back is itself the durable request for the next start.
select t.board_id, t.task_id from tasks.task t
join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where t.agent_review and t.review_stop is null and (
  t.status = 'review' or (t.status = 'ready' and c.owner_answer = 'sent_back')
  -- A failed personal attempt is retried by dispatch, within the same limits.
  or (t.status = 'ready' and t.board_id like 'person/%' and c.claim_no > 0)
)
order by t.task_id;
