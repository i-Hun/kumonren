-- After a lock this is its own statement, so that the state and the clock are
-- read when the wait is over.
select
  turn_id,
  tool,
  action_digest,
  approvers,
  state,
  decided_by,
  private_review,
  expires_at <= clock_timestamp() as expired
from approvals.request
where request_id = $1;
