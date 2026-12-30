-- Advances the revision before writing settings. A conditional save that loses
-- the comparison changes nothing.
with advanced as (
  update installation.state set revision = revision + 1
  where not $5::boolean or revision = $6::bigint
  returning revision
), removed as (
  delete from installation.setting
  where name = any($1::text[]) and name <> all($2::text[])
    and exists (select 1 from advanced)
), written as (
  insert into installation.setting (name, value, sealed)
  select * from unnest($2::text[], $3::text[], $4::boolean[])
  where exists (select 1 from advanced)
  on conflict (name) do update set value = excluded.value, sealed = excluded.sealed
)
select revision from advanced;
