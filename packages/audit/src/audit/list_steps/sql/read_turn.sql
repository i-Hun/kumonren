-- The events of these kinds of one turn in order, then the money that was
-- recorded after its final event, numbered on from it, with the facts that a
-- list of steps shows, empty where there is none. One statement, so the end of
-- the turn and its events are one snapshot. A turn without such an event is one
-- row with the number 0.
select c.final_sequence, coalesce(e.sequence, 0) as sequence,
  coalesce(e.kind, '') as kind,
  coalesce(e.facts ->> 'request_id', '') as request_id,
  coalesce(e.facts ->> 'model_actual', e.facts ->> 'route', '') as model,
  coalesce(e.facts ->> 'document', e.facts ->> 'tool', '') as subject,
  coalesce(e.facts ->> 'person', '') as person
from audit.turn_counter c
left join lateral (
  select sequence, kind, facts
  from audit.event
  where turn_id = c.turn_id and kind = any($2::text[])
  union all
  select c.final_sequence + sequence, kind, facts
  from audit.late_event
  where turn_id = c.turn_id and kind = any($2::text[])
) e on true
where c.turn_id = $1
order by e.sequence;
