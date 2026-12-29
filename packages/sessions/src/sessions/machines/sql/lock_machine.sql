select machine_id from sessions.machine where credential_hash = $1 for update;
