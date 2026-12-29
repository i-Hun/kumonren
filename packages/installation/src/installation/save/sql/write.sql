-- Drops the replaced names that get no value, stores the others and counts the
-- save, all in one statement.
with removed as (
  delete from installation.setting
  where name = any($1::text[]) and name <> all($2::text[])
), written as (
  insert into installation.setting (name, value, sealed)
  select * from unnest($2::text[], $3::text[], $4::boolean[])
  on conflict (name) do update set value = excluded.value, sealed = excluded.sealed
)
update installation.state set revision = revision + 1
returning revision;
