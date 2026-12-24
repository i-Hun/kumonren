-- The usual renewal: a live claim answers with its turn, in one statement. No
-- row says only that this was not the usual case.
--
-- A lease that was moved less than a tenth of $3 seconds ago is not locked and
-- not written, only read: a write for every request of an engine would leave a
-- dead row each time. So a lease may be shorter than asked by that tenth, never
-- by more.
--
-- An older one is locked first, and only then compared with the clock: a holder
-- that only locked the row left it as it was, so PostgreSQL would not evaluate a
-- condition of the update again, and a lease that ended during the wait would
-- be moved. `materialized` must stay, as in `lock_claim`.
--
-- It takes the lock of the turn without the one of the session. It is part of no
-- deadlock only because it runs in a transaction of its own: it waits for one
-- lock, holds nothing meanwhile and gives the lock back at its end. It changes
-- only the end of the lease, which no decision about a session takes from it
-- without the lock of the turn.
with locked as materialized (
  select lease_expires_at
  from sessions.turn
  where turn_id = $1 and claim_number = $2
    and state = 'running' and stop_requested_at is null
    and lease_expires_at < clock_timestamp() + make_interval(secs => $3::int * 0.9)
  for update
),

moved as (
  update sessions.turn
  set lease_expires_at = greatest(
    lease_expires_at,
    clock_timestamp() + make_interval(secs => $3::int)
  )
  where turn_id = $1
    and exists (
      select 1 from locked where lease_expires_at > clock_timestamp()
    )
  returning turn_id
)

select turn_id from moved
union all
select turn_id from sessions.turn
where turn_id = $1 and claim_number = $2
  and state = 'running' and stop_requested_at is null
  and lease_expires_at >= clock_timestamp() + make_interval(secs => $3::int * 0.9);
