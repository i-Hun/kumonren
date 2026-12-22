-- Holds the row lock of a turn, so that a request of another engine waits.
select turn_id
from sessions.turn
where turn_id = $1
for update;
