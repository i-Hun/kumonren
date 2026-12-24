-- Neither a waiting or disabled person nor one who withdrew it. The second check is for a
-- withdrawal at the same moment.
with vouched as (
  update people.person
  set confirmed_at = clock_timestamp()
  where id = $1
    and disabled_at is null
    and admitted_at is not null
    and not exists (
      select 1 from people.background_grant
      where person_id = $1 and sealed is null
    )
  returning id
)
insert into people.background_grant as g (person_id, sealed)
select id, $2::bytea from vouched
on conflict (person_id) do update
set
  sealed = excluded.sealed,
  asking_since = null,
  silent_at = null,
  granted_at = clock_timestamp()
where g.sealed is not null
returning true as given;
