-- The open questions that this person may answer, the oldest first.
select
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as expires_at,
  to_char(created_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as cursor_time
from approvals.request
where $1 = any (approvers) and state = 'open' and expires_at > clock_timestamp()
  and (created_at, request_id) >
    (coalesce(nullif($2::text, '')::timestamptz, '-infinity'::timestamptz), $3::text)
order by created_at, request_id
limit $4;
