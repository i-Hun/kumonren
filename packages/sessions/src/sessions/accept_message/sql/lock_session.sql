-- Creates the session on its first message and locks its row until commit. A
-- later message does not change the sandbox of the session.
insert into sessions.session (session_id, sandbox_name)
values ($1, $2)
on conflict (session_id) do update set session_id = excluded.session_id
returning last_sequence;
