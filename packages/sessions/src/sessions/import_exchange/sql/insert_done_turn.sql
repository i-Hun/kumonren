-- A turn that another platform ran and answered at the time $4, in seconds
-- since 1970. It was never claimed here; the constraints of a finished turn ask
-- for a claim, so it has one that no engine holds: its own id, over already.
insert into sessions.turn
  (turn_id, session_id, message_sequence, state, claim_key, claim_number,
   lease_expires_at, created_at, finished_at)
values
  ($1, $2, $3, 'done', $1, 1,
   to_timestamp($4), to_timestamp($4), to_timestamp($4));
