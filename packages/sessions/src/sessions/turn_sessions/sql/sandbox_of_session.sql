-- The sandbox where new turns of the session work.
select sandbox_name from sessions.session where session_id = $1;
