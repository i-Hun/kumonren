-- The answer of an imported turn. There is no private draft of it.
insert into sessions.answer (turn_id, body, private_draft, created_at)
values ($1, $2, '', to_timestamp($3));
