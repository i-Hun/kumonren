-- What was sent into these conversations by runs, and the events behind it.
update triggers.run
set event = null, message = null
where session_id = any($1::text[]);
