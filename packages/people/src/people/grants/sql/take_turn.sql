-- One statement takes the turn and gives the token: one that was read before the
-- turn may have been replaced since. The lock of the person makes callers wait
-- for each other, so the next one sees what this one wrote.
with stale as (
  select id, issuer
  from people.person
  where id = $1
    and disabled_at is null
    and admitted_at is not null
    and (
      confirmed_at is null
      or confirmed_at < clock_timestamp() - make_interval(secs => $2)
    )
  for update
)
update people.background_grant g
set asking_since = clock_timestamp()
from stale
where g.person_id = stale.id
  and g.sealed is not null
  and (
    g.asking_since is null
    or g.asking_since < clock_timestamp() - make_interval(secs => $3)
  )
  -- A provider that is silent says nothing about the others.
  and not exists (
    select 1
    from people.background_grant other
    join people.person p on p.id = other.person_id
    where p.issuer = stale.issuer
      and other.silent_at > clock_timestamp() - make_interval(secs => $4)
  )
returning g.sealed;
