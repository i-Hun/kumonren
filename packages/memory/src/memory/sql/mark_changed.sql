-- The entry of this record in the index is out of date. `default` is the next
-- version, taken when the row is held.
insert into memory.index_change (record_id) values ($1)
on conflict (record_id) do update set version = default, refused = false;
