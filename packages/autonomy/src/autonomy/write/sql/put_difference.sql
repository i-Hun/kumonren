insert into autonomy.difference (person, aspect, value)
values ($1, $2, $3)
on conflict (person, aspect) do update set value = excluded.value;
