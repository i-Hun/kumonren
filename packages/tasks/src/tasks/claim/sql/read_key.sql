select task_id, claim_no, worker_id
from tasks.claim
where claim_key = $1;
