-- The request that opened this turn and every correction, even unread ones.
select m.request_key
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = $1
union all
select c.request_key
from sessions.message c
where c.target_turn_id = $1;
