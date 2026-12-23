-- Replay locks the parent and turn separately, then verifies the key.
select turn_id from sessions.turn where claim_key = $1;
