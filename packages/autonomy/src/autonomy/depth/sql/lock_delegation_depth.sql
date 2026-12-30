-- The person may not lower the ceiling between this check and committing a split.
insert into autonomy.person (person) values ($1)
on conflict (person) do update set delegation_depth = autonomy.person.delegation_depth
returning delegation_depth;
