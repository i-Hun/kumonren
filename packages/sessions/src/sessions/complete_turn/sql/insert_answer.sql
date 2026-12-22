-- Stores the answer and the private draft of one turn.
insert into sessions.answer (turn_id, body, private_draft)
values ($1, $2, $3);
