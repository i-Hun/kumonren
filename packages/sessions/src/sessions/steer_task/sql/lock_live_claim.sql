-- The session is already held. Read the time after locking the exact turn.
with locked as materialized (
  select state, stop_requested_at, lease_expires_at
  from sessions.turn where session_id = $1 and turn_id = $2
  for update
)
select state from locked where state = 'running' and stop_requested_at is null
  and lease_expires_at > clock_timestamp();
