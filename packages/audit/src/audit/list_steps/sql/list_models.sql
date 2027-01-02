-- The models that answered in each of these turns, in the order of their first
-- answer, and whether one of the requests they answered fits the pattern.
select turn_id, facts ->> 'model_actual' as model,
  bool_or(facts ->> 'request_id' ~ $2) as fits
from (
  select turn_id, false as late, sequence, facts
  from audit.event
  where turn_id = any($1::text[]) and kind = 'usage.settled'
  union all
  select turn_id, true, sequence, facts
  from audit.late_event
  where turn_id = any($1::text[]) and kind = 'usage.settled'
) settled
where facts ? 'request_id' and facts ? 'model_actual'
group by turn_id, facts ->> 'model_actual'
order by turn_id, bool_and(late), min(sequence) filter (where not late), min(sequence);
