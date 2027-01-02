-- The arguments, in full, of the calls of one tool in these turns that were
-- answered with this text before the next reply. The first condition on a reply
-- only spares the reading of the others.
with reply as materialized (
  select turn_id, sequence, body,
    lead(sequence, 1, 9223372036854775807)
      over (partition by turn_id order by sequence) as next
  from history.event
  where turn_id = any($1::text[]) and kind = 'model_reply'
),
call as materialized (
  select r.turn_id, r.sequence, r.next, c.place, c.item ->> 'id' as id,
    c.item ->> 'arguments' as arguments
  from reply r
  cross join lateral json_array_elements(
    replace(replace(replace(r.body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json -> 'tool_calls'
  ) with ordinality as c(item, place)
  where strpos(r.body, '"' || $2::text || '"') > 0 and c.item ->> 'name' = $2
)
select c.turn_id, c.arguments
from call c
where exists (
  select 1
  from history.event e
  cross join lateral (select replace(replace(replace(e.body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json as body) m
  where e.turn_id = c.turn_id and e.sequence > c.sequence and e.sequence < c.next
    and e.kind = 'tool_result'
    and m.body ->> 'call_id' = c.id and m.body ->> 'content' = $3
)
order by c.turn_id, c.sequence, c.place;
