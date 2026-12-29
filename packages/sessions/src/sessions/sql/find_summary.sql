select through_sequence, body from sessions.summary
where writer_id = $1 and request_key = $2;
