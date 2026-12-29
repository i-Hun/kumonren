select
  coalesce(bool_or(claim_no = $2 and comment_id = $3), false) as this_one,
  coalesce(bool_or(reason_digest = $4), false) as same_reason
from tasks.handed
where task_id = $1;
