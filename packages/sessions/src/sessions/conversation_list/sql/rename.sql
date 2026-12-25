-- What the person calls the conversation.
update sessions.session
set title = $2
where session_id = $1;
