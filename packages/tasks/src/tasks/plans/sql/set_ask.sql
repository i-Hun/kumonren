insert into tasks.board_plan (board_id, ask) values ($1, $2)
on conflict (board_id) do update set ask = excluded.ask;
