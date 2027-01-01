-- The caller already holds the card lock. Leave a newly bound opening
-- pending so the next pass can stop it before recording the reason. With $10 a
-- result that waits for the review goes to a person: no agent will judge it.
update tasks.task t set review_stop = $4,
  agent_review = not ($10::boolean and t.status = 'review'),
  review_class = case when $10::boolean and t.status = 'review' then 'legacy' else t.review_class end,
  person_checks = t.person_checks or ($10::boolean and t.status = 'review')
from tasks.claim c
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3 and t.status = $5
  and t.agent_review and t.review_stop is null
  and c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.verification_session is not distinct from nullif($6::text, '')
  and c.verification_turn is not distinct from nullif($7::text, '')
  and c.review_session is not distinct from nullif($8::text, '')
  and c.review_turn is not distinct from nullif($9::text, '');
