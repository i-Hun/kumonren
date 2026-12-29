insert into autonomy.conversation (session_id, person, mode, quote)
values ($1, $2, $3, nullif($4::text, ''))
on conflict (session_id) do update
set person = excluded.person, mode = excluded.mode, quote = excluded.quote;
