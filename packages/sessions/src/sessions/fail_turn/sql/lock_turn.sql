-- Locks the turn row until commit.
select turn_id, session_id, state, claim_key, failure_code
from sessions.turn
where turn_id = $1
for update;
