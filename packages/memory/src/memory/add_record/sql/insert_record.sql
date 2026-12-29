insert into memory.record (record_id, person, author, text)
values ($1, $2, $2, $3)
on conflict (record_id) do nothing;
