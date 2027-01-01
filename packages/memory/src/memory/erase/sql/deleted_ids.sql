-- The records that somebody deleted and that did not come back under the same
-- id since, for a restore to delete them again.
select record_id
from memory.deleted_record as deleted
where not exists (
  select 1 from memory.record as live where live.record_id = deleted.record_id
)
order by record_id;
