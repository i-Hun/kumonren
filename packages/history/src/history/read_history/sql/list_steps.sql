-- What these turns did, in order: the replies of the model and what became of
-- their calls. Openings and summaries stay out, which are the long ones.
select turn_id, sequence, kind, body
from history.event
where turn_id = any($1::text[])
  and kind in ('model_reply', 'tool_result', 'call_started', 'call_held')
order by turn_id, sequence;
