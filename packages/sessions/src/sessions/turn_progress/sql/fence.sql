-- Keep the old key, claim number and sandbox binding. Only normal takeover
-- can issue another grant. An unknown effect must not be woken by a timer.
update sessions.turn
set lease_expires_at = clock_timestamp(),
    stall_recoveries = stall_recoveries + case when $2::text = '' then 1 else 0 end,
    pause_reason = nullif($2::text, ''),
    waiting_until = case when $2::text <> '' then 'infinity'::timestamptz end
where turn_id = $1 and lease_expires_at > clock_timestamp()
returning turn_id;
