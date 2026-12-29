-- The run of an event, unless the event was taken before. The receiver holds the
-- trigger, so two equal bodies cannot pass the look back together.
insert into triggers.run (trigger_id, slot, planned_at, event)
select $1, $2, to_timestamp($3::bigint), $4
where not exists (
  select 1 from triggers.run
  where trigger_id = $1 and event = $4
    and planned_at > to_timestamp($3::bigint - $5::int)
    and $5::int > 0
)
on conflict (trigger_id, slot) do nothing;
