-- The id of a record that an agent wrote is kept: it is not written again.
with gone as (
  delete from memory.record where record_id = $1 returning record_id, turn_id
)
insert into memory.deleted_record (record_id)
select record_id from gone where turn_id is not null;
