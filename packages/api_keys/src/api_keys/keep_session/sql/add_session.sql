-- A conversation belongs to its first key for good.
insert into api_keys.session (session_id, key_id)
values ($1, $2)
on conflict (session_id) do nothing;
