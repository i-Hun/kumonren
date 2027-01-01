update sessions.machine set seen_at = clock_timestamp() where credential_hash = $1;
