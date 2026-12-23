select outcome, block_reason, block_note, owner_answer
from tasks.claim
where task_id = $1 and claim_no = $2;
