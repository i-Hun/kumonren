-- The previous id is the identity; a matching name never confers ownership.
select
  exists (
    select 1 from triggers.trigger
    where person_id = $1 and removed_at is null and id = nullif($3, '')
      and definition_version is not null
  ) as owned,
  exists (
    select 1 from triggers.trigger
    where person_id = $1 and removed_at is null
      and name = $2 and id is distinct from nullif($3, '')
  ) as taken;
