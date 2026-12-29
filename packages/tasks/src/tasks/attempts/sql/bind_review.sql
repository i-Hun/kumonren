-- Lock in session, card order. A person may have returned the submission
-- while the hub was opening its review. Roll back the message in that case.
with current_card as (
  select task_id, claim_no, review_class from tasks.task
  where board_id = $1 and task_id = $2 and claim_no = $3
    and status = 'review' and agent_review and review_stop is null
  for update
)
update tasks.claim c set review_session = $4, review_turn = $5
from current_card t where c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.result = $6
  and (t.review_class = 'legacy' or (t.review_class = 'change' and c.verification_turn is not null))
  and (c.review_turn is null or (c.review_session = $4 and c.review_turn = $5));
