update sessions.turn set warned_at = clock_timestamp()
where turn_id = $1 and lease_expires_at > clock_timestamp()
returning turn_id;
