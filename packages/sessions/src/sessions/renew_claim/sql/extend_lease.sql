-- Moves the end of the lease forward, never back.
update sessions.turn
set lease_expires_at = greatest(
  lease_expires_at,
  clock_timestamp() + make_interval(secs => $2::int)
)
where turn_id = $1;
