-- Every open question with who may answer it, the newest first.
select
  request_id,
  turn_id,
  tool,
  arguments,
  approvers,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as expires_at
from approvals.request
where state = 'open' and expires_at > now()
order by created_at desc
limit 200;
