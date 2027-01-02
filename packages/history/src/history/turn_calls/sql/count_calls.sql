-- How many tools the model called in each of these turns.
select turn_id,
  sum(json_array_length(replace(replace(replace(body, '\\', chr(1)), '\u0000', '\ufffd'), chr(1), '\\')::json -> 'tool_calls'))::bigint
    as calls
from history.event
where turn_id = any($1::text[]) and kind = 'model_reply'
group by turn_id;
