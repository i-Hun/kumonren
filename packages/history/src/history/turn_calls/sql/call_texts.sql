-- The name and the arguments of each call of these replies of a turn, cut to a
-- number of characters, and how many the arguments have.
select e.sequence as reply, c.place,
  left(c.item ->> 'name', $3) as name,
  left(c.item ->> 'arguments', $3) as arguments,
  length(c.item ->> 'arguments') as characters
from history.event e
cross join lateral json_array_elements(
  replace(replace(replace(e.body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json -> 'tool_calls'
) with ordinality as c(item, place)
where e.turn_id = $1 and e.sequence = any($2::bigint[]) and e.kind = 'model_reply'
order by e.sequence, c.place;
