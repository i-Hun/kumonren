insert into tasks.purpose_model (board_id, purpose, model) values ($1, $2, $3)
on conflict (board_id, purpose) do update set model = excluded.model;
