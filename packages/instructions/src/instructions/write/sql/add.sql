insert into instructions.version (person, number, text)
values ($1, $2, $3)
on conflict (person, number) do nothing
returning number
