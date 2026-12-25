-- The run of an event, unless the event was taken before.
insert into triggers.run (trigger_id, slot, planned_at, event)
values ($1, $2, to_timestamp($3::bigint), $4)
on conflict (trigger_id, slot) do nothing;
