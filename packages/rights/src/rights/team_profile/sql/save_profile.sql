insert into rights.team_profile (scope, name, mark)
values ($1, $2, $3)
on conflict (scope) do update set name = excluded.name, mark = excluded.mark;
