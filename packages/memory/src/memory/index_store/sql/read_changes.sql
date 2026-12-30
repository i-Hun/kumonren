-- Changes with the records as they are now: first those of deleted records,
-- however long others wait, then the oldest. A deleted record has no text. One
-- statement, so a version and its text belong together.
select change.record_id, change.version, record.scope, record.text
from memory.index_change as change
left join memory.record as record on record.record_id = change.record_id
  and record.agent is null
where not change.refused
order by record.record_id is not null, change.version
limit $1;
