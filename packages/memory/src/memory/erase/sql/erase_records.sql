-- The id of a record that an agent wrote is kept: it is not written again.
with gone as (
  delete from memory.record
  where record_id = any($1::text[])
  returning record_id, turn_id
),
kept as (
  insert into memory.deleted_record (record_id)
  select record_id from gone where turn_id is not null
  on conflict (record_id) do nothing
)
select record_id from gone;
