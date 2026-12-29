-- Locks a turn and the session that the caller knows for it, and says whether
-- this claim may still write. `due`: the lease has lost more than a tenth of $4
-- seconds since it was moved; for 0 seconds it never is.
--
-- The session comes first: a turn is only found through the answer of the
-- sub-select, which waits for the lock of the session. One statement is enough,
-- because every fact here is in the locked row itself, and a statement that
-- waited reads that row again. The clock is read after both locks, so
-- `materialized` must stay. What belongs to the turn in other tables may be
-- older: read it in a statement of its own.
with locked as materialized (
  select claim_number, state, stop_requested_at, lease_expires_at
  from sessions.turn
  where turn_id = $1
    and session_id = (
      select session_id from sessions.session
      where session_id = $2
      for update
    )
  for update
)
select
  (claim_number = $3 and state = 'running' and stop_requested_at is null
    and lease_expires_at > clock_timestamp()) is true as holds,
  (lease_expires_at < clock_timestamp() + make_interval(secs => $4::int * 0.9))
    is true as due
from locked;
