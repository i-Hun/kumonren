-- Every tool call of a turn in order, without its texts: the number of its
-- reply among the replies, where the reply is, its place there and what the
-- journal says of it before the next reply. The first result counts, without
-- one the last mark.
--
-- PostgreSQL cannot open a JSON text with a null character, so each query here
-- reads U+FFFD in its place. The pairs of backslashes are out of the way then: a
-- text may spell the six characters of the escape.
with event as materialized (
  select sequence, kind,
    case when kind = 'model_reply'
         then replace(replace(replace(body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json -> 'tool_calls' end as calls,
    case when kind <> 'model_reply'
         then replace(replace(replace(body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json ->> 'call_id' end as call_id,
    count(*) filter (where kind = 'model_reply') over (order by sequence) as number
  from history.event
  where turn_id = $1
    and kind in ('model_reply', 'tool_result', 'call_started', 'call_held')
),
call as (
  select e.number, e.sequence, c.place, c.item ->> 'id' as id
  from event e
  cross join lateral json_array_elements(e.calls) with ordinality as c(item, place)
  where e.kind = 'model_reply'
)
select distinct on (c.number, c.place)
  c.number, c.sequence as reply, c.place,
  coalesce(m.kind, '') as mark,
  coalesce(m.sequence, c.sequence) as changed
from call c
left join event m
  on m.number = c.number and m.call_id = c.id
order by c.number, c.place, (m.kind = 'tool_result') desc nulls last,
  case when m.kind = 'tool_result' then m.sequence else -m.sequence end;
