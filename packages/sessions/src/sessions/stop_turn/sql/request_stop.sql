-- Stores the wish to stop for the engine that holds the turn.
update sessions.turn
-- Keep the sandbox through the 30-second silence window even if the
-- engine learned of Stop at the very end of its lease. No work can renew
-- this deadline. Admitted operations keep their own fence after confirmation.
set stop_requested_at = clock_timestamp(),
    lease_expires_at = case when sandbox_name = '' then lease_expires_at
      else lease_expires_at + make_interval(secs => $2::int) end
where turn_id = $1;
