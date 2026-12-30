with saved as (
  insert into triggers.manual_run (trigger_id, request_digest)
  values ($1, $2)
  returning trigger_id, slot
)
insert into triggers.run (trigger_id, slot, planned_at)
select trigger_id, slot, now() from saved
returning slot;
