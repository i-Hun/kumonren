-- The caller already holds the card lock. Leave a newly bound opening
-- pending so the next pass can stop it before recording the reason.
update tasks.task t set review_stop = $4
from tasks.claim c
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3 and t.status = $5
  and t.agent_review and t.review_stop is null
  and c.task_id = t.task_id and c.claim_no = t.claim_no
  and c.verification_session is not distinct from nullif($6::text, '')
  and c.verification_turn is not distinct from nullif($7::text, '')
  and c.review_session is not distinct from nullif($8::text, '')
  and c.review_turn is not distinct from nullif($9::text, '');
