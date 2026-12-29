with current_card as (
  select task_id, claim_no from tasks.task
  where board_id = $1 and task_id = $2 and claim_no = $3
    and status = 'review' and agent_review and review_stop is null
    and review_class in ('result', 'change')
  for update
)
update tasks.claim c set verification_session = $4, verification_turn = $5
from current_card t where c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.result = $6 and c.review_turn is null
  and (c.verification_turn is null or (c.verification_session = $4 and c.verification_turn = $5));
