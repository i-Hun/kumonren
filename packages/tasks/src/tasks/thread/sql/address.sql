insert into tasks.thread_delivery
  (task_id, claim_no, comment_id, version, author, session_id, turn_id, sequence)
values ($1, $2, $3, $4, $5, $6, $7, $8);
