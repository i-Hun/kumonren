-- Takes the pass over a chat for `$2` milliseconds, unless another hub holds it.
insert into mattermost.pass as held (surface, holder, until)
values (
  $3, $1, clock_timestamp() + make_interval(secs => $2::int / 1000.0))
on conflict (surface)
do update set holder = excluded.holder, until = excluded.until
where held.holder = excluded.holder or held.until < clock_timestamp()
returning holder;
