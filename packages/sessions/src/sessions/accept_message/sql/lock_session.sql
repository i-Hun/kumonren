-- Creates the session on its first message and locks its row until commit.
insert into sessions.session (session_id)
values ($1)
on conflict (session_id) do update set session_id = excluded.session_id
returning last_sequence;
