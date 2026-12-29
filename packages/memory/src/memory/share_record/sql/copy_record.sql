-- The caller holds the source. A team that has a copy of it gets no second one.
insert into memory.record (record_id, team, author, source_id, text)
select $1, $2, author, record_id, text
from memory.record
where record_id = $3
on conflict (team, source_id) do nothing;
