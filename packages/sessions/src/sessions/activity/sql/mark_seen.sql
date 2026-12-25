-- Writes only when the mark differs.
update sessions.session
set seen_mark = $2
where session_id = $1 and seen_mark is distinct from $2;
