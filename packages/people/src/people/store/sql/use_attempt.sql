-- A second return of the same sign-in finds the row and adds nothing.
insert into people.used_attempt (id) values ($1)
on conflict (id) do nothing
returning true as first;
