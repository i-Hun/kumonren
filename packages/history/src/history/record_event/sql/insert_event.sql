-- Stores one event.
insert into history.event (turn_id, sequence, request_key, kind, body)
values ($1, $2, $3, $4, $5);
