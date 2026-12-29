insert into triggers.run (trigger_id, slot, planned_at)
values ($1, $2, to_timestamp($3::bigint))
on conflict (trigger_id, slot) do nothing;
