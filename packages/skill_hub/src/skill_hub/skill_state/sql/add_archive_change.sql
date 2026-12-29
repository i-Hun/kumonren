-- Writes nothing when the skill is already in the wanted state.
with last as (
  select change, archived
  from skill_hub.archive
  where scope = $1 and name = $2
  order by change desc
  limit 1
)
insert into skill_hub.archive (scope, name, change, archived, run_id, changed_by)
select
  $1,
  $2,
  coalesce((select change from last), 0) + 1,
  $3::boolean,
  nullif($4::text, ''),
  $5
where coalesce((select archived from last), false) <> $3::boolean;
