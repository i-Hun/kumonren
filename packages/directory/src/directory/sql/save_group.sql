insert into directory.team_group (id, name, external_id)
values ($1, $2, nullif($3, ''))
on conflict (id) do update
set name = excluded.name, external_id = excluded.external_id;
