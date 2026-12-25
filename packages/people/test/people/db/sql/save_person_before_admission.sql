-- How a hub from before the column `admitted_at` writes a person. It runs next to
-- this one during an update.
insert into people.person (id, issuer, subject, name, confirmed_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (issuer, subject) do update
set
  name = excluded.name,
  confirmed_at = clock_timestamp()
where people.person.disabled_at is null
returning id, name;
