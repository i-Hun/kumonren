-- The ids are kept, as for one deleted record.
with gone as (
  delete from memory.record
  where record_id = any($1::text[])
  returning record_id
),
kept as (
  insert into memory.deleted_record (record_id)
  select record_id from gone
  on conflict (record_id) do nothing
)
select record_id from gone;
