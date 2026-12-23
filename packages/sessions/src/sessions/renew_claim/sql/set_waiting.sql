-- The caller holds the turn lock. The time is RFC 3339.
update sessions.turn
set waiting_until = $2::text::timestamptz
where turn_id = $1;
