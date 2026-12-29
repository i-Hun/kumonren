-- Leases the turn that ended first of those that wait for their export. Two
-- hubs may choose the same turn at once; the second then waits for the row of
-- the first, finds its lease and gets no row, even though other turns wait. It
-- takes them on its next pass. A turn that was never taken goes before those
-- that failed, so failures cannot hold up the others.
with waiting as (
  select e.turn_id
  from audit.event e
  join audit.turn_counter c
    on c.turn_id = e.turn_id and c.final_sequence = e.sequence
  left join audit.turn_export x on x.turn_id = e.turn_id
  where e.kind in ('turn.done', 'turn.failed', 'turn.stopped')
    and e.created_at > now() - interval '1 hour'
    and (x.turn_id is null or (not x.exported and x.next_at <= now()))
  order by x.next_at nulls first, e.created_at, e.turn_id
  limit 1
)
insert into audit.turn_export as kept (turn_id, next_at)
select waiting.turn_id, now() + interval '1 minute'
from waiting
on conflict (turn_id) do update set next_at = excluded.next_at
where not kept.exported and kept.next_at <= now()
returning turn_id;
