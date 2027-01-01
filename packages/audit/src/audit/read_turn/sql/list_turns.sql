-- The events of these turns in order, then the money that was recorded after
-- the final event of each. The parts of a shown answer stay out: there are many
-- and they say nothing that the turn did. Squirrel has no timestamptz, so the
-- time is cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
select e.turn_id, false as late, e.sequence, e.kind, e.facts,
  e.created_at at time zone 'utc' as created_at
from audit.event e
where e.turn_id = any($1::text[]) and e.kind <> 'reply.text'
union all
select l.turn_id, true, l.sequence, l.kind, l.facts,
  l.created_at at time zone 'utc'
from audit.late_event l
where l.turn_id = any($1::text[])
order by turn_id, late, sequence;
