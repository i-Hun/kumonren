-- What the decision about a new event reads, after the lock of the turn: the
-- event stored earlier under this request key, if any, as `same_key`, and the
-- events that say which calls are open. These are the last reply of the model
-- and what followed it, or every event ($3): a checkpoint is checked against all.
select sequence, kind, body, false as same_key
from history.event
where turn_id = $1
  and sequence >= case when $3::bool then 1 else (
    select coalesce(max(sequence), 1)
    from history.event
    where turn_id = $1 and kind = 'model_reply'
  ) end
union all
select sequence, kind, body, true
from history.event
where turn_id = $1 and request_key = $2
order by same_key, sequence;
