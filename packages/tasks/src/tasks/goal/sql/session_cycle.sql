-- The latest cycle that a conversation holds.
select task_id, claim_no, cycle_no, coalesce(message_sequence, 0)
  as message_sequence
from tasks.cycle
where session_id = $1
order by claim_no desc, cycle_no desc
limit 1;
