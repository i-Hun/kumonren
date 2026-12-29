-- Locks the person until the session is written, so a person who is being
-- disabled gets none. $5 lets the person in; without it a new one waits, and one
-- who was let in earlier stays.
insert into people.person (id, issuer, subject, name, confirmed_at, admitted_at)
values (
  $1, $2, $3, $4, clock_timestamp(),
  case when $5 then clock_timestamp() end
)
on conflict (issuer, subject) do update
set
  name = excluded.name,
  confirmed_at = clock_timestamp(),
  admitted_at = coalesce(people.person.admitted_at, excluded.admitted_at)
where people.person.disabled_at is null
returning id, name, admitted_at is not null as admitted;
