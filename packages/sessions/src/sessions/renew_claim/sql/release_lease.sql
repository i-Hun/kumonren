-- Expire the lease without clearing its fence, sandbox binding or request key.
-- Stop, renewal and takeover all use the same session and turn locks.
update sessions.turn
set lease_expires_at = clock_timestamp()
where turn_id = $1 and lease_expires_at > clock_timestamp()
returning turn_id;
