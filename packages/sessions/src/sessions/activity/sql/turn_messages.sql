-- The turn that this message opened or that took it in: the message that opened
-- it and those it took in, in the order sent.
with found as (
  select coalesce(t.turn_id, m.target_turn_id) as turn_id
  from sessions.message m
  left join sessions.turn t
    on t.session_id = m.session_id and t.message_sequence = m.sequence
  where m.session_id = $1 and m.sequence = $2
)
select t.turn_id, m.sequence, m.automated,
       m.sequence = t.message_sequence as opens
from found
join sessions.turn t on t.turn_id = found.turn_id
join sessions.message m on m.session_id = t.session_id
  and (m.sequence = t.message_sequence or m.target_turn_id = t.turn_id)
where not m.turn_only
order by m.sequence;
