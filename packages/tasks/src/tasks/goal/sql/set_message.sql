-- The message of a cycle. The first one stays.
update tasks.cycle
set message_sequence = $4
where task_id = $1 and claim_no = $2 and cycle_no = $3
  and message_sequence is null;
