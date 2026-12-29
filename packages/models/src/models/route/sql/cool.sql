-- The later reset wins; a shorter ask cannot shorten a known one.
insert into models.cooldown (quota, until_at)
values ($1, clock_timestamp() + $2::int * interval '1 millisecond')
on conflict (quota) do update
set until_at = greatest(models.cooldown.until_at, excluded.until_at);
