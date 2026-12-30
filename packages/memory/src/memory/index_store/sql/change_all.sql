insert into memory.index_change (record_id)
select record_id from memory.record where agent is null
on conflict (record_id) do update set version = default, refused = false;
