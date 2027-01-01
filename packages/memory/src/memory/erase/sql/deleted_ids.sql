-- The records that somebody deleted, for a restore to delete them again.
select record_id from memory.deleted_record order by record_id;
