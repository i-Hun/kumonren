-- The id is kept: a record that an agent wrote is not written again, and a
-- restore deletes the record again.
with gone as (
  delete from memory.record where record_id = $1 returning record_id
)
insert into memory.deleted_record (record_id)
select record_id from gone
on conflict (record_id) do nothing;
