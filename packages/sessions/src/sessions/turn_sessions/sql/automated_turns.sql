-- No message or answer text, and no later personal turns in a run's session.
select t.session_id, m.sequence, m.request_key, t.turn_id
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = any($1::text[]) and m.automated;
