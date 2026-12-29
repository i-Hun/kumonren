update delegation.split set closed_at = clock_timestamp()
where lead_turn_id = $1 and call_id = $2 and generation = $3 and closed_at is null;
