-- The summary that a person asked for could not be made.
update sessions.session set compact_sequence = null
where session_id = $1;
