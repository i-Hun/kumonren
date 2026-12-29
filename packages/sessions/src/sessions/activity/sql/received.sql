-- The sequence of the message stored under this request key, if any.
select sequence from sessions.message where session_id = $1 and request_key = $2;
