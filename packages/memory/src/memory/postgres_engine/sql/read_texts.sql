-- The texts as they are now. A record that is gone, or that has another scope
-- than its vector, is left out.
select record.record_id, record.text
from unnest($1::text[], $2::text[]) as wanted (record_id, scope)
join memory.record as record on record.record_id = wanted.record_id
where record.team = wanted.scope or 'person/' || record.person = wanted.scope;
