-- The message of a cycle was sent again: the row follows it.
update tasks.cycle
set message_sequence = $5
where task_id = $1 and claim_no = $2 and cycle_no = $3
  and message_sequence = $4 and verdict is null;
