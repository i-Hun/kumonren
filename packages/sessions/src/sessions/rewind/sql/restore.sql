-- Take back an undo whose retry was refused.
update sessions.turn set undone_by = null
where session_id = $1 and undone_by = $2;
