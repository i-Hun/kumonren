-- No use case changes the sandbox of a session. A test does, to show that a
-- claimed turn does not follow it.
update sessions.session set sandbox_name = $2 where session_id = $1;
