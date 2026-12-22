-- The last reply of the model and what followed it: enough to know which calls
-- are open.
select sequence, kind, body
from history.event
where turn_id = $1
  and sequence >= (
    select coalesce(max(sequence), 1)
    from history.event
    where turn_id = $1 and kind = 'model_reply'
  )
order by sequence;
