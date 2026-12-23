-- Stores one accepted message.
insert into sessions.message (session_id, sequence, request_key, body, delivery)
values ($1, $2, $3, $4, 'next');
