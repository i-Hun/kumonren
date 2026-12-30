-- The exact automated opening of each named turn, not later messages.
select t.session_id, m.sequence
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = any($1::text[]) and m.automated;
