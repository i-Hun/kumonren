-- Locks the turn row until commit.
select turn_id
from sessions.turn
where turn_id = $1
for update;
