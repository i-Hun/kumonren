-- The newest question of the turn that still takes an answer.
select
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  state,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as expires_at,
  expires_at <= clock_timestamp() as expired
from approvals.request
where turn_id = $1 and state = 'open' and expires_at > clock_timestamp()
order by created_at desc
limit 1;
