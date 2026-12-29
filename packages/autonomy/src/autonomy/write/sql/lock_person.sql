-- The mode of this person, empty when they chose none, with their row locked
-- until the transaction ends.
insert into autonomy.person (person)
values ($1)
on conflict (person) do update set mode = autonomy.person.mode
returning coalesce(mode, '') as mode;
