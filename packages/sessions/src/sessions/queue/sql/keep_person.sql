-- Read when a turn of an automated message opens. The caller holds the session.
update sessions.session set person = $2
where session_id = $1 and person is distinct from $2;
