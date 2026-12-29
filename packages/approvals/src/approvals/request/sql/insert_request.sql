-- Stores an open question. The same request id at the same moment waits here
-- and then inserts nothing; the caller compares it with the stored row.
insert into approvals.request (
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  approvers,
  expires_at
)
values (
  $1, $2, $3, $4, $5, $6,
  clock_timestamp() + $7::int * interval '1 second'
)
on conflict (request_id) do nothing;
