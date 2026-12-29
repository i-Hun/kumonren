-- Of each of these turns the replies and results from its last model reply on.
with reply as (
  select turn_id, max(sequence) as sequence
  from history.event
  where turn_id = any($1::text[]) and kind = 'model_reply'
  group by turn_id
)
select e.turn_id, e.sequence, e.kind, e.body
from history.event e
join reply r on r.turn_id = e.turn_id and e.sequence >= r.sequence
where e.kind in ('model_reply', 'tool_result')
order by e.turn_id, e.sequence;
