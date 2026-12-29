-- After a lock this is its own statement, so that the answer and the clock are
-- read when the wait is over.
select
  question_id,
  turn_id,
  text,
  options,
  fallback,
  answer,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as expires_at,
  expires_at <= clock_timestamp() as expired
from questions.question
where question_id = $1;
