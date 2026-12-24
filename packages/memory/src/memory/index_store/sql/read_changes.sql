-- The oldest changes with the records as they are now. A deleted record has no
-- text. One statement, so a version and its text belong together.
select change.record_id, change.version, record.person, record.team, record.text
from memory.index_change as change
left join memory.record as record on record.record_id = change.record_id
where not change.refused
order by change.version
limit $1;
