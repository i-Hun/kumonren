-- Takes the pass for `$2` milliseconds, unless another hub holds it.
insert into mattermost.pass as held (holder, until)
values ($1, clock_timestamp() + make_interval(secs => $2::int / 1000.0))
on conflict (only_one)
do update set holder = excluded.holder, until = excluded.until
where held.holder = excluded.holder or held.until < clock_timestamp()
returning holder;
