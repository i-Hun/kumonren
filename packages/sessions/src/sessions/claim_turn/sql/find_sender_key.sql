-- The API key that sent the message of this turn, NULL for a person.
select m.api_key_id
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = $1;
