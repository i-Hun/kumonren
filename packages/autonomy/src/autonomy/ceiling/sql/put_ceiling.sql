insert into autonomy.ceiling (board, task, level) values ($1, $2, $3)
on conflict (board, task) do update set level = excluded.level;
