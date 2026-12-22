-- Events of one turn after a number and not after its final event. One
-- statement, so the counter and the events are one snapshot. A turn without a
-- new event is one row without an event; its time is a placeholder, because
-- squirrel cannot see that this expression may be null. Squirrel has no
-- timestamptz, so the time is cast to a timestamp at UTC.
select
  turn_counter.last_sequence,
  turn_counter.final_sequence,
  event.sequence,
  event.kind,
  event.facts,
  coalesce(event.created_at, 'epoch') at time zone 'utc' as created_at
from audit.turn_counter
left join audit.event
  on event.turn_id = turn_counter.turn_id
  and event.sequence > $2
  and event.sequence <= coalesce(turn_counter.final_sequence, turn_counter.last_sequence)
where turn_counter.turn_id = $1
order by event.sequence
limit $3;
