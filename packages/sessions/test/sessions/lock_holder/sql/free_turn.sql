-- The turn when nobody has its row lock, otherwise nothing.
select turn_id
from sessions.turn
where turn_id = $1
for update skip locked;
