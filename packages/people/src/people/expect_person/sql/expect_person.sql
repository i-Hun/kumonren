-- A person whom a company directory names, let in before they sign in. One who
-- is here already is locked and left as they are.
insert into people.person (id, issuer, subject, name, admitted_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (issuer, subject) do update set subject = excluded.subject
returning
  id,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted;
