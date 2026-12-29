-- A turn never changes session. Lock its parent before taking the turn lock.
select s.session_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.turn_id = $1
for update of s;
