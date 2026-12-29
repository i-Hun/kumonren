-- The latest message that the person of this turn's conversation typed, when it
-- was written in microseconds since 1970, whether this turn has it, and whether
-- the conversation has had a message that no person typed.
select m.sequence, m.body,
  (extract(epoch from m.created_at) * 1000000)::bigint as written_at,
  coalesce(m.sequence = t.message_sequence or m.target_turn_id = t.turn_id, false)
    as in_turn,
  exists (
    select 1 from sessions.message a
    where a.session_id = t.session_id and a.automated
  ) as automated_input
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and not m.automated
where t.turn_id = $1
order by m.sequence desc
limit 1;
