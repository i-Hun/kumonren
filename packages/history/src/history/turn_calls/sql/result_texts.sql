-- These results of a turn, cut to a number of characters, and how many they have.
select e.sequence, left(r.content, $3) as content, length(r.content) as characters
from history.event e
cross join lateral (
  select replace(replace(replace(e.body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json ->> 'content' as content
) r
where e.turn_id = $1 and e.sequence = any($2::bigint[]) and e.kind = 'tool_result'
order by e.sequence;
