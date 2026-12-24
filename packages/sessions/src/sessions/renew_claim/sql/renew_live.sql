-- The usual renewal: a live claim answers with its turn, in one statement. No
-- row says only that this was not the usual case.
--
-- A lease that was moved less than a tenth of $3 seconds ago is not written, only
-- read: a write for every request of an engine would leave a dead row each time.
-- So a lease may be shorter than asked by that tenth, never by more.
--
-- It takes the lock of the turn without the one of the session. It waits for one
-- lock, holds nothing meanwhile and gives the lock back at its end, so it is part
-- of no deadlock. It changes only the end of the lease, which no decision about a
-- session takes from it without the lock of the turn. After a wait the update
-- checks the row again as it is then.
with moved as (
  update sessions.turn
  set lease_expires_at = greatest(
    lease_expires_at,
    clock_timestamp() + make_interval(secs => $3::int)
  )
  where turn_id = $1 and claim_number = $2
    and state = 'running' and stop_requested_at is null
    and lease_expires_at > clock_timestamp()
    and lease_expires_at < clock_timestamp() + make_interval(secs => $3::int * 0.9)
  returning turn_id
)
select turn_id from moved
union all
select turn_id from sessions.turn
where turn_id = $1 and claim_number = $2
  and state = 'running' and stop_requested_at is null
  and lease_expires_at >= clock_timestamp() + make_interval(secs => $3::int * 0.9);
