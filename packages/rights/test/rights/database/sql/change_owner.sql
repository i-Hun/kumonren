-- A test gives a conversation to somebody else.
update rights.session
set person = 'eve'
where session_id = $1;
