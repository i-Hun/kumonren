-- Those of these turns that belong to the session, with the message that opened
-- each.
select t.turn_id, m.body
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.turn_id = any($2::text[]);
