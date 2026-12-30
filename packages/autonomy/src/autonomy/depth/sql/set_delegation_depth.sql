insert into autonomy.person (person, delegation_depth) values ($1, $2)
on conflict (person) do update set delegation_depth = excluded.delegation_depth;
