-- The newest 20 ended turns of the session before the message of this one.
select previous.turn_id, previous.message_sequence
from sessions.turn active
join sessions.message here on here.session_id = active.session_id and here.sequence = active.message_sequence
join sessions.turn previous on previous.session_id = active.session_id
join sessions.message m on m.session_id = previous.session_id and m.sequence = previous.message_sequence
where active.turn_id = $1 and previous.state <> 'running'
  and previous.undone_by is null
  and coalesce(m.position, m.sequence) < coalesce(here.position, here.sequence)
order by coalesce(m.position, m.sequence) desc
limit 20;
