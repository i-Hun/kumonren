-- Locks the person until the session is written, so a person who is being
-- disabled gets none.
insert into people.person (id, issuer, subject, name, confirmed_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (issuer, subject) do update
set
  name = excluded.name,
  confirmed_at = clock_timestamp()
where people.person.disabled_at is null
returning id, name;
