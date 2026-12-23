-- The key may change while the parent lock waits. Recheck it on the turn.
select t.turn_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.claim_key = $1
for update of s;
