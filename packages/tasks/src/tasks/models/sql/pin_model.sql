insert into tasks.model_pin (board_id, purpose, operation, model, source)
values ($1, $2, $3, $4, $5)
on conflict (board_id, purpose, operation) do nothing
returning model, source;
