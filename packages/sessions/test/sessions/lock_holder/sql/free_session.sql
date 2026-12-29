-- The session of a turn when nobody has its row lock, otherwise nothing.
select s.session_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.turn_id = $1
for update of s skip locked;
